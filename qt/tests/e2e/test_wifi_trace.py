"""Observe the Qt request hand-off and headers while two Wi-Fi polls overlap.

When Wi-Fi status stalls, the dial journal must identify which requests Qt
received for sending. The Wi-Fi trace contract is a separate UUIDv4 per real
GET and a matching hand-off line from Api.request. On the base, neither exists.
"""

import os
import re
import socket
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Queue
from threading import Event, Thread
from urllib.parse import urlsplit
from uuid import UUID

from dialctl import DialClient


def test_wifi_config_dispatch_has_one_trace_id_per_overlapping_request(tmp_path):
    wifi_path = "/api/v1/wifi/config"
    control_path = "/api/v1/settings/wifi_trace_fixture"
    requests = Queue()
    release = Event()
    replies = {
        wifi_path: b'{"status":{"connected":true,"connection_name":"FixtureWifi"}}',
        "/api/v1/profile/list": b'[{"id":"fixture-espresso","name":"Fixture espresso"}]',
        "/api/v1/pour-over/profile/list": b'{"profiles":[]}',
        "/api/v1/notifications": b"[]",
    }

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = urlsplit(self.path).path
            if path in (wifi_path, control_path):
                requests.put((self.command, path, self.headers.get_all("X-Meticulous-Wifi-Trace")))
            if path == wifi_path and self.command == "GET":
                release.wait(10)
            body = replies.get(path, b"{}")
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            self.do_GET()

        def log_message(self, *_args):
            pass

    qt_dir = Path(__file__).resolve().parents[2]
    binary = os.environ.get("DIAL_QT_BINARY", str(qt_dir / "build/amd64/meticulous-dial-qt"))
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        test_port = reservation.getsockname()[1]
    log_path = tmp_path / "dial.log"
    env = {**os.environ, "DIAL_EXTERNAL_SERVICES": "0", "DIAL_SENTRY_DSN": "", "CONFIG_PATH": str(tmp_path)}
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as backend, log_path.open("w") as log:
        server = Thread(target=backend.serve_forever, daemon=True)
        server.start()
        command = [binary, "--api", f"http://127.0.0.1:{backend.server_port}", "--test-port", str(test_port),
                   "--qml-dir", str(qt_dir / "qml"), "--storage", str(tmp_path / "storage.json"),
                   "--screen", "profileHome"]
        with subprocess.Popen(command, env=env, stdout=log, stderr=subprocess.STDOUT) as process:
            dial = None
            try:
                deadline = time.monotonic() + 8
                while True:
                    assert process.poll() is None, log_path.read_text()
                    try:
                        with socket.create_connection(("127.0.0.1", test_port), timeout=0.5):
                            break
                    except ConnectionRefusedError:
                        assert time.monotonic() < deadline, log_path.read_text()
                        time.sleep(0.05)
                dial = DialClient(test_port)
                result = dial.call({"cmd": "eval", "js": 'Api.getWiFiStatus(); Api.getWiFiStatus(); '
                                                            'Api.getSettings("wifi_trace_fixture"); '
                                                            'Api.setWiFiConfig({})'})
                assert "error" not in result, result
                seen = [requests.get(timeout=5) for _ in range(4)]
                assert ("GET", control_path, None) in seen
                assert ("POST", wifi_path, None) in seen
                ids = [headers[0] for method, path, headers in seen
                       if (method, path) == ("GET", wifi_path) and headers and len(headers) == 1]
                assert len(set(ids)) == 2, seen
                assert all(UUID(value).version == 4 and UUID(value).hex == value for value in ids)
                lines = log_path.read_text().splitlines()
                traces = [match.groups() for line in lines if (match := re.search(
                    r"wifi_config dispatch trace_id=([a-f0-9]{32}) dial_mono_ms=(\d+)$", line))]
                assert {trace_id for trace_id, _ in traces} == set(ids)
                assert len(traces) == 2
                assert int(traces[0][1]) <= int(traces[1][1])
                assert not any("FixtureWifi" in line for line in lines if "wifi_config dispatch" in line)
            finally:
                release.set()
                if dial:
                    dial.close()
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                backend.shutdown()
                server.join()
