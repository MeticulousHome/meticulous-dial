"""Observe the Qt request hand-off for ordinary GETs and the real idle clock.

When Wi-Fi status stalls, the dial journal must identify which requests Qt
received for sending. The Wi-Fi trace contract is a separate UUIDv4 per real
GET and a matching hand-off line from Api.request. The original XHR-only trace
missed the idle clock when the timeout workaround selected the native transport.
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

import pytest

from dialctl import DialClient


WIFI_PATH = "/api/v1/wifi/config"
CONTROL_PATH = "/api/v1/settings/wifi_trace_fixture"
DISPATCH = re.compile(r"wifi_config dispatch trace_id=([a-f0-9]{32}) dial_mono_ms=(\d+)$")


@pytest.fixture
def trace_dial(tmp_path):
    requests = Queue()
    release = Event()
    replies = {
        WIFI_PATH: b'{"status":{"connected":true,"connection_name":"FixtureWifi"}}',
        "/api/v1/profile/list": b'[{"id":"fixture-espresso","name":"Fixture espresso"}]',
        "/api/v1/pour-over/profile/list": b'{"profiles":[]}',
        "/api/v1/notifications": b"[]",
    }

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = urlsplit(self.path).path
            if path in (WIFI_PATH, CONTROL_PATH):
                requests.put((self.command, path, self.headers.get_all("X-Meticulous-Wifi-Trace")))
            if path == WIFI_PATH and self.command == "GET":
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
                yield dial, requests, log_path
            finally:
                release.set()
                try:
                    if dial:
                        dial.close()
                finally:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                    backend.shutdown()
                    server.join()


def dispatches(log_path):
    lines = [line for line in log_path.read_text().splitlines() if "wifi_config dispatch" in line]
    matches = [DISPATCH.search(line) for line in lines]
    assert all(matches), lines
    return [(match[1], int(match[2])) for match in matches]


def test_wifi_config_dispatch_has_one_trace_id_per_overlapping_request(trace_dial):
    dial, requests, log_path = trace_dial
    result = dial.call({"cmd": "eval", "js": 'Api.getWiFiStatus(); Api.getWiFiStatus(); '
                                             'Api.getSettings("wifi_trace_fixture"); '
                                             'Api.setWiFiConfig({})'})
    assert "error" not in result, result
    seen = [requests.get(timeout=5) for _ in range(4)]
    assert ("GET", CONTROL_PATH, None) in seen
    assert ("POST", WIFI_PATH, None) in seen
    if os.environ.get("DIAL_EXPECT_ISOLATED_WIFI") == "1":
        # Even an explicit trace value cannot leave via a different native route.
        result = dial.call({"cmd": "eval", "js": 'Native.requestBackendWithTimeout('
                           '"GET", "/api/v1/settings/wifi_trace_fixture", "", 1000, false, '
                           'function() {}, "69231cf148804814b32492a982ac7a01")'})
        assert "error" not in result, result
        assert requests.get(timeout=5) == ("GET", CONTROL_PATH, None)
    ids = [headers[0] for method, path, headers in seen
           if (method, path) == ("GET", WIFI_PATH) and headers and len(headers) == 1]
    assert len(set(ids)) == 2, seen
    assert all(UUID(value).version == 4 and UUID(value).hex == value for value in ids)
    traces = dispatches(log_path)
    assert {trace_id for trace_id, _ in traces} == set(ids)
    assert len(traces) == 2
    assert traces[0][1] <= traces[1][1]


def test_idle_clock_poll_dispatch_matches_header(trace_dial):
    """Enter the idle route and measure its actual NetworkStatus poll while held.

    Run with DIAL_EXPECT_ISOLATED_WIFI=1 on a combined build to require the shared
    timed request in Api. This case failed before the native hand-off carried the
    same diagnostic ID as the XHR hand-off.
    """
    dial, requests, log_path = trace_dial
    result = dial.call({"cmd": "eval", "js": "Device.isOnline = true; Idle.forceIdle()"})
    assert "error" not in result, result
    dial.wait_screen("idle")
    method, path, headers = requests.get(timeout=5)
    assert (method, path) == ("GET", WIFI_PATH)
    if os.environ.get("DIAL_EXPECT_ISOLATED_WIFI") == "1":
        pending = dial.call({"cmd": "eval", "js": "typeof Native.requestBackendWithTimeout === 'function' "
                                                   "&& !!Api._idleWiFiRequest"})
        assert pending.get("value") == "true", pending
    assert headers and len(headers) == 1, headers
    trace_id = headers[0]
    assert UUID(trace_id).version == 4 and UUID(trace_id).hex == trace_id
    assert [logged_id for logged_id, _ in dispatches(log_path)] == [trace_id]
