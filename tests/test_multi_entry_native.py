#!/usr/bin/env python3
"""Native parser and isolated loopback TCP tests; no production profile or credentials."""
import argparse
import contextlib
import http.client
import http.server
import importlib.util
import json
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.request

NODES = ['Fixture-A', 'Fixture-B']
PEERS = {'127.0.0.2', '127.0.0.3'}


def get_renderer(path):
    spec = importlib.util.spec_from_file_location('multi_entry_fixture', path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.render


def config(render, kind, ports, listen, health=None, timeout=1000):
    if kind == 'sing-box':
        group = json.loads(render(kind, NODES, timeout))
        if health:
            group['url'] = health
        return {'log': {'disabled': True},
                'inbounds': [{'type': 'mixed', 'tag': 'fixture-in', 'listen': '127.0.0.1', 'listen_port': listen}],
                'outbounds': [{'type': 'socks', 'tag': n, 'server': '127.0.0.1', 'server_port': p, 'version': '5'}
                              for n, p in zip(NODES, ports)] + [group],
                'route': {'final': 'VPS-Entry'}}
    fragment = render('mihomo', NODES, timeout)
    assert fragment.startswith('- ')
    group = json.loads(fragment[2:])
    if health:
        group['url'] = health
    return {'mixed-port': listen, 'allow-lan': False, 'bind-address': '127.0.0.1',
            'mode': 'rule', 'log-level': 'silent', 'ipv6': False,
            'proxies': [{'name': n, 'type': 'socks5', 'server': '127.0.0.1', 'port': p, 'udp': True}
                        for n, p in zip(NODES, ports)],
            'proxy-groups': [group], 'rules': ['MATCH,VPS-Entry']}


def dump(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False) + '\n', encoding='utf-8')
    return path


def commands(kind, binary, path):
    if kind == 'sing-box':
        return [binary, 'check', '-c', str(path)], [binary, 'run', '-c', str(path)]
    return [binary, '-t', '-d', str(path.parent), '-f', str(path)], [binary, '-d', str(path.parent), '-f', str(path)]


def check(kind, binary, path):
    cmd, _ = commands(kind, binary, path)
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20, check=False)
    if result.returncode:
        # All input in this fixture is synthetic. Limit diagnostic size.
        raise RuntimeError(f'{kind} parser rejected fixture: {result.stdout.decode(errors="replace")[-1200:]}')


def free_ports(count):
    with contextlib.ExitStack() as stack:
        sockets = [stack.enter_context(socket.socket()) for _ in range(count)]
        for sock in sockets:
            sock.bind(('127.0.0.1', 0))
        return [s.getsockname()[1] for s in sockets]


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


def start(stack, kind, binary, path, port):
    _, cmd = commands(kind, binary, path)
    log = stack.enter_context(path.with_suffix('.log').open('wb'))
    proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
    stack.callback(stop, proc)
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f'{kind} process exited during startup')
        try:
            with socket.create_connection(('127.0.0.1', port), timeout=0.2):
                return proc
        except OSError:
            time.sleep(0.1)
    raise RuntimeError(f'{kind} listener not ready')


class Target(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        if self.path == '/health':
            self.do_HEAD()
            return
        peer = self.client_address[0]
        self.server.probe_peers.append(peer)
        body = peer.encode('ascii')
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


@contextlib.contextmanager
def target_server():
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Target)
    server.probe_peers = []
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2)


def probe(port, target, timeout=1.0):
    conn = http.client.HTTPConnection('127.0.0.1', port, timeout=timeout)
    try:
        conn.request('GET', f'http://127.0.0.1:{target}/probe', headers={'Connection': 'close'})
        response = conn.getresponse()
        body = response.read(128).decode('ascii', errors='replace')
        if response.status == 200:
            if body not in PEERS:
                raise RuntimeError('unexpected egress or direct bypass in synthetic fixture')
            return body
    except (OSError, http.client.HTTPException):
        pass
    finally:
        conn.close()
    return None


def wait_peer(port, target, peers, seconds):
    start_time = time.monotonic()
    while time.monotonic() - start_time < seconds:
        remaining = seconds - (time.monotonic() - start_time)
        peer = probe(port, target, timeout=max(0.05, min(1.0, remaining)))
        if peer in peers:
            return peer, round((time.monotonic() - start_time) * 1000)
        time.sleep(0.05)
    return None, None


def run_case(render, kind, binary, sing_box, root):
    root.mkdir()
    a, b, listener = free_ports(3)
    path = root / 'client.json'
    for ms in (500, 1000):
        dump(path, config(render, kind, [a, b], listener, timeout=ms))
        check(kind, binary, path)
    print(f'{kind}: NATIVE_CONFIG_CHECK=PASS', flush=True)
    with target_server() as target, contextlib.ExitStack() as stack:
        target_port = target.server_address[1]
        health = f'http://127.0.0.1:{target_port}/health'
        servers = {}
        for i, port in enumerate([a, b], 2):
            peer = f'127.0.0.{i}'
            upstream = dump(root / f'upstream-{i}.json', {
                'log': {'disabled': True},
                'inbounds': [{'type': 'socks', 'tag': 'in', 'listen': '127.0.0.1', 'listen_port': port}],
                'outbounds': [{'type': 'direct', 'tag': 'out', 'inet4_bind_address': peer}],
                'route': {'final': 'out'},
            })
            check('sing-box', sing_box, upstream)
            servers[peer] = (start(stack, 'sing-box', sing_box, upstream, port), upstream, port)
        # Keep exported timing/strategy intact. Only replace the external test URL with loopback.
        dump(path, config(render, kind, [a, b], listener, health=health))
        check(kind, binary, path)
        client = start(stack, kind, binary, path, listener)
        selected, _ = wait_peer(listener, target_port, PEERS, 8)
        if selected is None:
            raise RuntimeError(f'{kind} healthy fixture did not forward')
        print(f'{kind}: HEALTHY_TCP=PASS', flush=True)
        if kind == 'mihomo':
            seen = {selected}
            for _ in range(8):
                peer = probe(listener, target_port)
                if peer:
                    seen.add(peer)
            if seen != PEERS:
                raise RuntimeError('mihomo did not use both healthy round-robin members')
            print('mihomo: ROUND_ROBIN_TWO_MEMBERS=PASS', flush=True)
        stop(servers[selected][0])
        other = PEERS - {selected}
        peer, elapsed = wait_peer(listener, target_port, other, 5)
        print(f'{kind}: ONE_DOWN_FIRST_SUCCESS_MS={elapsed if peer else "NOT_WITHIN_5000"}', flush=True)
        print(f'{kind}: ONE_SECOND_TARGET={"OBSERVED" if peer and elapsed <= 1000 else "NOT_MET_IN_SAMPLE"}', flush=True)
        for proc, _, _ in servers.values():
            stop(proc)
        for _ in range(3):
            if probe(listener, target_port) is not None:
                raise RuntimeError(f'{kind}: unexpected success with both upstreams stopped')
        if any(p not in PEERS for p in target.probe_peers):
            raise RuntimeError(f'{kind}: direct egress observed')
        if client.poll() is not None:
            raise RuntimeError(f'{kind}: client stopped unexpectedly')
        print(f'{kind}: ALL_DOWN_NO_DIRECT_TCP=PASS', flush=True)
        _, upstream, port = servers[selected]
        start(stack, 'sing-box', sing_box, upstream, port)
        recovered, recovery_ms = wait_peer(listener, target_port, {selected}, 5)
        print(f'{kind}: RECOVERY_FIRST_SUCCESS_MS={recovery_ms if recovered else "NOT_WITHIN_5000"}', flush=True)
        if any(p not in PEERS for p in target.probe_peers):
            raise RuntimeError(f'{kind}: direct egress observed during recovery')


def self_test(render):
    for kind in ('sing-box', 'mihomo'):
        cfg = config(render, kind, [19001, 19002], 19003)
        assert 'DIRECT' not in json.dumps(cfg) and '127.0.0.1' in json.dumps(cfg)
        assert config(render, kind, [19001, 19002], 19003, 'http://127.0.0.1:19004/health') != cfg
    assert len(set(free_ports(3))) == 3
    with target_server() as target:
        conn = http.client.HTTPConnection('127.0.0.1', target.server_address[1], timeout=2)
        conn.request('GET', '/probe')
        assert conn.getresponse().read() == b'127.0.0.1'
        conn.close()
        assert target.probe_peers == ['127.0.0.1']
    print('NATIVE_FIXTURE_SELF_TEST=PASS (not native kernel execution)')


def surge_check(render):
    # Never read or upload an installed profile. Only the fixed synthetic fixture is sent.
    profile = ('[General]\ndns-server = system\n\n[Proxy]\n'
               'Fixture-A = socks5, 127.0.0.1, 19001\n'
               'Fixture-B = socks5, 127.0.0.1, 19002\n\n[Proxy Group]\n'
               + render('surge', NODES) + '\n[Rule]\nFINAL,VPS-Entry-Smart\n')
    req = urllib.request.Request('https://services.nssurge.com/v1/config/validate',
                                 data=profile.encode('utf-8'),
                                 headers={'Content-Type': 'text/plain'}, method='POST')
    try:
        with urllib.request.urlopen(req, timeout=12) as response:
            result = json.loads(response.read(65536))
    except (OSError, ValueError, urllib.error.URLError):
        print('SURGE_OFFICIAL_PARSER=PENDING_SERVICE_UNAVAILABLE', flush=True)
        return
    if result.get('valid') is not True:
        raise RuntimeError('Surge official parser did not accept the fixed synthetic profile')
    print('SURGE_OFFICIAL_PARSER=PASS (synthetic profile only)', flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--module', type=Path, default=Path(__file__).resolve().parents[1] / 'modules/multi-entry/multi_entry.py')
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--sing-box')
    parser.add_argument('--mihomo')
    parser.add_argument('--legacy-sing-box')
    parser.add_argument('--surge-online', action='store_true')
    args = parser.parse_args()
    render = get_renderer(args.module)
    self_test(render)
    if args.self_test:
        return
    if not args.sing_box or not args.mihomo:
        parser.error('both native executable paths are required')
    with tempfile.TemporaryDirectory(prefix='multi-entry-native-') as temp:
        root = Path(temp)
        if args.legacy_sing_box:
            path = dump(root / 'legacy.json', config(render, 'sing-box', [19001, 19002], 19003))
            check('sing-box', args.legacy_sing_box, path)
            print('LEGACY_SING_BOX_CONFIG_CHECK=PASS', flush=True)
        run_case(render, 'sing-box', args.sing_box, args.sing_box, root / 'sb')
        run_case(render, 'mihomo', args.mihomo, args.sing_box, root / 'mh')
    print('NATIVE_LOOPBACK_TCP_SMOKE=PASS; one-second and recovery observations above are separate acceptance evidence')
    if args.surge_online:
        surge_check(render)


if __name__ == '__main__':
    main()
