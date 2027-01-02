"""Run only from test-hysteria2.sh with the verified HY2 release binary."""
import contextlib
import http.server
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time

binary, folder = sys.argv[1:]
root = Path(folder)
os.umask(0o077)


def local_port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return str(sock.getsockname()[1])


@contextlib.contextmanager
def running(mode, config):
    path = root / (mode + ".json")
    path.write_text(json.dumps(config))
    with (root / (mode + ".log")).open("wb") as out:
        proc = subprocess.Popen([binary, mode, "--disable-update-check", "-c", str(path)],
                                stdout=out, stderr=out, stdin=subprocess.DEVNULL)
        try:
            yield proc
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)


def wait_for(proc, mode, marker):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if marker in (root / (mode + ".log")).read_bytes():
            return
        if proc.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(mode + " failed loopback check")


class Endpoint(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"hy2-test-ok")


udp = local_port(socket.SOCK_DGRAM)
server = json.loads((root / "local.json").read_text())
server["listen"] = "127.0.0.1:" + udp
uri = (root / "import").read_text().strip().replace(":34443?", ":" + udp + "?")
proxy = "127.0.0.1:" + local_port(socket.SOCK_STREAM)
client = {"server": uri, "socks5": {"listen": proxy}}
with running("server", server) as srv, http.server.HTTPServer(("127.0.0.1", 0), Endpoint) as httpd:
    wait_for(srv, "server", b"server up and running")
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    with running("client", client) as cli:
        wait_for(cli, "client", b"SOCKS5 server listening")
        reply = subprocess.check_output(["curl", "-q", "-fsS", "--max-time", "6",
                                         "--noproxy", "", "--proxy", "socks5h://" + proxy,
                                         "http://127.0.0.1:" + str(httpd.server_port)])
        if reply != b"hy2-test-ok":
            raise RuntimeError("unexpected loopback response")
    httpd.shutdown()
    previous = root / "old-pin"
    rejected = previous.read_text() if previous.exists() else "0" * 64
    client["server"] = uri.split("pinSHA256=")[0] + "pinSHA256=" + rejected
    with running("client", client) as cli:
        wait_for(cli, "client", b"no certificate matches the pinned hash")
        if cli.wait(timeout=5) == 0:
            raise RuntimeError("bad fingerprint accepted")
print("PASS: official HY2 QUIC + URI + SOCKS5 roundtrip, wrong pin rejected")
