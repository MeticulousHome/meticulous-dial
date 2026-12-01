"""Exercise the home and sleep clocks with an isolated Dial and a loopback-only HTTP fake.

The fixture launches the amd64 build used by run-dev.sh. Set DIAL_QT_BINARY to run a different local
build. The fake records the profile requests and controls their replies without running any actions.
"""

import json
import os
import socket
import subprocess
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer
from threading import Event, Lock, Thread
from urllib.parse import urlsplit

import pytest

from dial import Screen
from dialctl import DialClient

QT = Path(__file__).resolve().parents[2]
WIFI = "/api/v1/wifi/config"
LOAD = "/api/v1/profile/load"
START = "/api/v1/action/start"
BLOCKER = "/test/connection"
PROFILE = {"id": "fake-espresso", "name": "Fake espresso"}


class FakeBackend(ThreadingHTTPServer):
    def __init__(self):
        self.idle_screen = "analog"
        self.gates = {}
        self.responses = {}
        self._counts = Counter()
        self._lock = Lock()
        super().__init__(("127.0.0.1", 0), Handler)

    def server_bind(self):
        # Keep the fixture on loopback, including name resolution.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address

    def block(self, path):
        self.gates[path] = Event()
        return self.gates[path]

    def count(self, path):
        with self._lock:
            return self._counts[path]

    def reply(self, path):
        with self._lock:
            self._counts[path] += 1
        if gate := self.gates.get(path):
            gate.wait(15)
        data = {
            "/api/v1/settings/": {"idle_screen": self.idle_screen},
            "/api/v1/notifications": [],
            "/api/v1/profile/list": [PROFILE],
            "/api/v1/pour-over/profile/list": {"profiles": []},
            WIFI: {"status": {"connected": True}},
            LOAD: PROFILE,
            START: {"action": "start", "status": "ok"},
        }.get(path, {})
        return self.responses.get(path, (200, json.dumps(data).encode(), 0))


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        path = urlsplit(self.path).path
        status, body, missing_bytes = self.server.reply(path)
        self.close_connection = True
        if status is None:
            return  # The fake received the request and closed before sending headers.
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body) + missing_bytes))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass  # The Dial aborted the request while the fake was blocked.

    do_POST = do_GET

    def log_message(self, *_args):
        pass


def wait_for(predicate, what, timeout=7):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if value := predicate():
            return value
        time.sleep(0.05)
    pytest.fail(f"Timed out waiting for {what}")


def js(screen, code):
    answer = screen.c.call({"cmd": "eval", "js": code})
    assert "error" not in answer, answer
    return answer["value"]


@pytest.fixture
def isolated_dial(tmp_path, request):
    with FakeBackend() as backend, socket.socket() as port_reservation:
        port_reservation.bind(("127.0.0.1", 0))
        port = port_reservation.getsockname()[1]
        port_reservation.close()
        thread = Thread(target=backend.serve_forever, daemon=True)
        thread.start()
        binary = os.environ.get("DIAL_QT_BINARY", str(QT / "build/amd64/meticulous-dial-qt"))
        env = {**os.environ, "DIAL_EXTERNAL_SERVICES": "0", "CONFIG_PATH": str(tmp_path)}
        command = [binary, "--api", f"http://127.0.0.1:{backend.server_port}",
                   "--test-port", str(port), "--qml-dir", str(QT / "qml"),
                   "--storage", str(tmp_path / "storage.json"), "--screen", "profileHome"]
        client = None
        try:
            with (tmp_path / "dial.log").open("w") as log, subprocess.Popen(
                    command, env=env, stdout=log, stderr=subprocess.STDOUT) as process:
                try:
                    def connect():
                        assert process.poll() is None, (tmp_path / "dial.log").read_text()
                        try:
                            return DialClient(port)
                        except ConnectionRefusedError:
                            return None

                    client = wait_for(connect, "the isolated Dial's test port")
                    screen = Screen(client, request.node.name)
                    wait_for(lambda: screen.active_card() == PROFILE["name"], "the fake espresso profile")
                    # The stand-in serves REST only. Simulate that the Dial has previously connected.
                    js(screen, "Device.isOnline = true")
                    yield screen, backend
                finally:
                    if client:
                        client.close()
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
        finally:
            for gate in backend.gates.values():
                gate.set()
            backend.shutdown()
            thread.join()


def test_sleep_clock_recovers_from_one_stalled_request(isolated_dial):
    """Changing clocks while Wi-Fi stalls must share the pending GET and display status after retry.

    The five-second budget is Api.getIdleWiFiStatus's, and "Ready" comes from the fake's connected status.
    Previously each clock mounted a new unbounded request alongside the stalled one.
    """
    screen, backend = isolated_dial
    release_wifi = backend.block(WIFI)
    js(screen, "Idle.forceIdle()")
    screen.wait_for_route("idle")
    wait_for(lambda: backend.count(WIFI) == 1, "the first Wi-Fi poll")
    for variant in ("digital", "metCat", "analog", "digital"):
        backend.idle_screen = variant
        js(screen, f'BackendSettings.data = {{ idle_screen: "{variant}" }}')
    time.sleep(0.25)
    assert backend.count(WIFI) == 1

    # The next mount can fetch after the first request times out. Release the old server reply too.
    time.sleep(5)
    release_wifi.set()
    backend.idle_screen = "metCat"
    js(screen, 'BackendSettings.data = { idle_screen: "metCat" }')
    wait_for(lambda: backend.count(WIFI) == 2, "a fresh Wi-Fi poll")
    screen.wait_for_text("Ready", timeout_s=2)


def test_profile_load_reply_after_deadline_cannot_start_brew(isolated_dial):
    """A load delayed past ProfileHome.startTimeoutMs cannot start; a new hold sends one start.

    Before the fix, releasing the blocked load advanced to /action/start even after the hold expired.
    """
    screen, backend = isolated_dial
    release_load = backend.block(LOAD)
    screen.controls.hold(1.5)
    wait_for(lambda: backend.count(LOAD) == 1, "the held profile load")
    time.sleep(5.1)
    release_load.set()
    time.sleep(0.3)
    assert backend.count(START) == 0
    assert screen.route() == "profileHome"

    screen.controls.hold(1.5)
    screen.wait_for_route("heating", timeout_s=5)
    assert backend.count(LOAD) == 2
    assert backend.count(START) == 1


@pytest.mark.parametrize("response", [
    (200, b'{"action":"start","status":"ok"}', 10),
    (None, b"", 0),
    (200, b"", 0),
    (200, b'{"action":"start","status":', 0),
], ids=["partial-200", "no-headers", "empty-200", "invalid-json-200"])
def test_start_without_confirmation_is_not_retried(isolated_dial, response):
    """An incomplete transfer or an invalid acknowledgment leaves the Dial on home.

    Even the documented success object is insufficient until HTTP completes. A peer close before
    the headers can trigger Qt's own retry after the fake received the request. A completed 200
    must still contain the action handler's success object before the Dial opens heating.
    """
    screen, backend = isolated_dial
    backend.responses[START] = response
    screen.controls.hold(1.5)
    wait_for(lambda: backend.count(START) > 0, "the start attempt")
    wait_for(lambda: screen.route() != "profileHome" or
             js(screen, "!router.current.item.startPending") == "true", "the completed attempt")
    assert backend.count(START) == 1
    assert screen.route() == "profileHome"
    assert js(screen, "router.current.item.startPending || Profiles.profileStarting") == "false"

    del backend.responses[START]
    screen.controls.hold(1.5)
    screen.wait_for_route("heating", timeout_s=5)
    assert backend.count(START) == 2


@pytest.mark.parametrize("status", [400, 409, 500])
def test_start_preserves_completed_http_errors(isolated_dial, status):
    """A complete backend rejection still exposes the HTTP status and decoded error to the Dial.

    Qt raises its own error for these HTTP statuses. Treating it as a failed connection would
    lose the status and the backend's error message.
    """
    screen, backend = isolated_dial
    data = {"status": "error", "action": "start", "error": "Fake backend rejected start"}
    backend.responses[START] = (status, json.dumps(data).encode(), 0)
    js(screen, 'router.objectName = ""; Api.startProfile(5000).catch(error => { '
               "router.objectName = JSON.stringify(error) }); 'sent'")
    result = wait_for(lambda: js(screen, "router.objectName"), "the HTTP rejection")
    assert json.loads(result) == {"status": status, "data": data, "message": data["error"]}
    assert backend.count(START) == 1


def test_queued_start_is_aborted_before_connections_are_freed(isolated_dial):
    """A start queued behind six stalled connections expires within the home sequence's budget.

    The fake records no start after it frees the connections. Without the action timeout, Qt would
    send the old request when those connections became available.
    """
    screen, backend = isolated_dial
    release_load = backend.block(LOAD)
    release_connections = backend.block(BLOCKER)
    screen.controls.hold(1.5)
    wait_for(lambda: backend.count(LOAD) == 1, "the held profile load")
    js(screen, f'for (let i = 0; i < 6; ++i) Api.get("{BLOCKER}?" + i, '
               '{ timeout: 12000, isolated: true }).catch(() => {})')
    wait_for(lambda: backend.count(BLOCKER) == 5, "five connections in addition to the profile load", 2)
    release_load.set()
    wait_for(lambda: backend.count(BLOCKER) == 6, "the sixth stalled connection", 2)
    time.sleep(5.1)
    assert backend.count(START) == 0
    release_connections.set()
    time.sleep(0.5)
    assert backend.count(START) == 0
    assert screen.route() == "profileHome"


def test_home_can_start_with_a_stalled_wifi_poll_and_busy_shared_pool(isolated_dial):
    """The idle status poll and six ordinary HTTP requests cannot block a new hold-to-start.

    The backend's successful load and start replies select heating. Previously the start used the
    saturated QML HTTP pool and could only proceed once those connections were released.
    """
    screen, backend = isolated_dial
    backend.block(WIFI)
    backend.block(BLOCKER)
    js(screen, "Idle.forceIdle()")
    screen.wait_for_route("idle")
    wait_for(lambda: backend.count(WIFI) == 1, "the stalled Wi-Fi poll")
    js(screen, "Idle.resetTimer()")
    screen.wait_for_route("profileHome")
    js(screen, f'for (let i = 0; i < 6; ++i) Api.get("{BLOCKER}?" + i).catch(() => {{}})')
    wait_for(lambda: backend.count(BLOCKER) >= 5, "the occupied shared pool", 2)

    screen.controls.hold(1.5)
    screen.wait_for_route("heating", timeout_s=4)
    assert backend.count(LOAD) == 1
    assert backend.count(START) == 1
