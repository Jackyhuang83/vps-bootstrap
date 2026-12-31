#!/usr/bin/env python3
"""Loopback-only validation with the checksum-verified pinned Xray. No production config."""
import contextlib
import http.server
import json
import os
import pathlib
import re
import secrets
import socket
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import uuid

SIZE = 8192
LONG_SIZE = 384 * 1024
PAYLOAD = b"r" * SIZE
HOST = "127.0.0.1"

def run(cmd, **kwargs):
    return subprocess.run(cmd, check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          timeout=15, **kwargs).stdout

def recv_exact(sock, n):
    data = bytearray()
    while len(data) < n:
        part = sock.recv(n - len(data))
        if not part:
            raise RuntimeError("unexpected EOF")
        data.extend(part)
    return bytes(data)

class EchoTLS(socketserver.BaseRequestHandler):
    def handle(self):
        try:
            with self.server.context.wrap_socket(self.request, server_side=True) as sock:
                sock.settimeout(35)
                size = int.from_bytes(recv_exact(sock, 4), "big")
                if size not in (SIZE, LONG_SIZE):
                    return
                payload = b"r" * size
                if recv_exact(sock, size) != payload:
                    return
                sock.sendall(b"A")
                if recv_exact(sock, 1) == b"G":
                    sock.sendall(payload)
        except (OSError, RuntimeError):
            pass

class Http(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", str(len(PAYLOAD)))
        self.end_headers()
        self.wfile.write(PAYLOAD)

    def log_message(self, *args):
        pass

@contextlib.contextmanager
def serve(handler, context=None):
    with socketserver.ThreadingTCPServer((HOST, 0), handler) as server:
        server.daemon_threads = True
        server.context = context
        th = threading.Thread(target=server.serve_forever, daemon=True)
        th.start()
        try:
            yield server.server_address[1]
        finally:
            server.shutdown()
            th.join(timeout=3)

def free_port():
    with socket.socket() as s:
        s.bind((HOST, 0))
        return s.getsockname()[1]

@contextlib.contextmanager
def core(binary, path, config, port):
    path.write_text(json.dumps(config))
    path.chmod(0o600)
    run([binary, "run", "-test", "-config", str(path)])
    child = subprocess.Popen([binary, "run", "-config", str(path)],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(80):
            if child.poll() is not None:
                raise RuntimeError("Xray exited during startup")
            try:
                with socket.create_connection((HOST, port), timeout=0.1):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            raise RuntimeError("Xray listener not ready")
        yield
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()

def fallback(port, size=SIZE):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    c.check_hostname = False
    c.verify_mode = ssl.CERT_NONE  # Deliberate, ephemeral loopback fixture certificate only.
    c.minimum_version = ssl.TLSVersion.TLSv1_3
    c.set_alpn_protocols(["http/1.1"])
    with socket.create_connection((HOST, port), timeout=35) as raw:
        with c.wrap_socket(raw, server_hostname="fixture.example") as sock:
            start = time.monotonic()
            sock.sendall(size.to_bytes(4, "big") + b"r" * size)
            assert recv_exact(sock, 1) == b"A"
            up = time.monotonic() - start
            start = time.monotonic()
            sock.sendall(b"G")
            assert recv_exact(sock, size) == b"r" * size
            return up, time.monotonic() - start

def auth(socks_port, http_port):
    start = time.monotonic()
    body = run(["curl", "--noproxy", "", "--socks5-hostname", f"{HOST}:{socks_port}",
                "--max-time", "12", "-fsS", f"http://{HOST}:{http_port}/"])
    assert body == PAYLOAD
    return time.monotonic() - start

def main():
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp)
        cert, key = path / "cert.pem", path / "key.pem"
        run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
             "-nodes", "-keyout", str(key), "-out", str(cert), "-days", "1",
             "-subj", "/CN=fixture.example", "-addext", "subjectAltName=DNS:fixture.example"])
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.minimum_version = ssl.TLSVersion.TLSv1_3
        tls.set_alpn_protocols(["h2", "http/1.1"])
        tls.load_cert_chain(cert, key)
        with serve(EchoTLS, tls) as target_port, serve(Http) as http_port:
            if len(sys.argv) == 1:
                up, down = fallback(target_port)
                assert max(up, down) < 3
                assert max(fallback(target_port, LONG_SIZE)) < 3
                print("PASS: loopback TLS test fixture (8 and 384 KiB)")
                return
            binary = sys.argv[1]
            profile = json.loads(os.environ["REALITY_TEST_STRICT"])
            balanced = json.loads(os.environ["REALITY_TEST_BALANCED"])
            assert all(profile[k] == {"afterBytes": 0, "bytesPerSec": 1024, "burstBytesPerSec": 1024}
                       for k in ("limitFallbackUpload", "limitFallbackDownload"))
            for name, lo, hi in (("limitFallbackUpload", 16, 32), ("limitFallbackDownload", 32, 64)):
                params = balanced[name]
                assert lo * 1024 <= params["bytesPerSec"] <= hi * 1024
                assert all(64 * 1024 <= params[k] <= 128 * 1024 for k in ("afterBytes", "burstBytesPerSec"))
            output = run([binary, "x25519"]).decode()
            private = re.search(r"^Private(?:Key| key):\s*(\S+)", output, re.M)
            public = re.search(r"^(?:Password(?: \(PublicKey\))?|Public key):\s*(\S+)", output, re.M)
            assert private and public, "Xray key output unsupported"
            uid = str(uuid.uuid4())
            sid = secrets.token_hex(8)
            port, socks = free_port(), free_port()
            while socks == port:
                socks = free_port()
            def config(limits):
                return {"log": {"loglevel": "none"}, "inbounds": [{
                    "listen": HOST, "port": port, "protocol": "vless",
                    "settings": {"clients": [{"id": uid, "flow": "xtls-rprx-vision"}], "decryption": "none"},
                    "streamSettings": {"network": "tcp", "security": "reality",
                        "realitySettings": {"dest": f"{HOST}:{target_port}", "serverNames": ["fixture.example"],
                                            "privateKey": private.group(1), "shortIds": [sid], **limits}}
                }], "outbounds": [{"protocol": "freedom"}]}
            client = {"log": {"loglevel":"none"},
                "inbounds": [{"listen": HOST, "port": socks, "protocol": "socks", "settings": {"auth":"noauth"}}],
                "outbounds": [{"protocol":"vless","settings":{"vnext":[{"address":HOST,"port":port,
                    "users":[{"id":uid,"encryption":"none","flow":"xtls-rprx-vision"}]}]},
                    "streamSettings":{"network":"tcp","security":"reality",
                        "realitySettings":{"serverName":"fixture.example","fingerprint":"chrome",
                            "publicKey":public.group(1),"shortId":sid,"spiderX":"/"}}}]}
            with core(binary, path / "server.json", config({}), port), core(binary, path / "client.json", client, socks):
                baseline = fallback(port)
                baseline_long = fallback(port, LONG_SIZE)
                baseline_auth = auth(socks, http_port)
            with core(binary, path / "server.json", config(profile), port), core(binary, path / "client.json", client, socks):
                strict = fallback(port)
                strict_auth = auth(socks, http_port)
            with core(binary, path / "server.json", config(balanced), port), core(binary, path / "client.json", client, socks):
                balanced_small = fallback(port)
                balanced_long = fallback(port, LONG_SIZE)
                balanced_auth = auth(socks, http_port)
            print(f"8 KiB fallback baseline up/down={baseline[0]:.2f}/{baseline[1]:.2f}s; strict={strict[0]:.2f}/{strict[1]:.2f}s; balanced={balanced_small[0]:.2f}/{balanced_small[1]:.2f}s")
            print(f"384 KiB fallback baseline up/down={baseline_long[0]:.2f}/{baseline_long[1]:.2f}s; balanced={balanced_long[0]:.2f}/{balanced_long[1]:.2f}s")
            print(f"balanced configured upload/download={balanced['limitFallbackUpload']['bytesPerSec']//1024}/{balanced['limitFallbackDownload']['bytesPerSec']//1024} KiB/s")
            print(f"authenticated baseline/strict/balanced={baseline_auth:.2f}/{strict_auth:.2f}/{balanced_auth:.2f}s")
            assert max(baseline + baseline_long) < 3, "unexpectedly slow unthrottled control"
            assert min(strict) >= 5, "strict fallback direction not throttled"
            assert max(balanced_small) < 3, "balanced initial small flow unexpectedly slow"
            assert min(balanced_long) >= 1.0, "balanced sustained fallback direction not throttled"
            assert max(strict_auth, balanced_auth) < max(4, baseline_auth + 3), "authenticated flow slowed"
            print("PASS: real Xray strict and balanced fallback plus authenticated proxy A/B")

if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        # Never print subprocess commands or raw output that could contain temporary key data.
        print("FAIL: real Xray fixture:", type(exc).__name__)
        if isinstance(exc, (AssertionError, RuntimeError)):
            print(str(exc))
        sys.exit(1)
