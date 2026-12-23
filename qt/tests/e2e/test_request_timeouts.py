"""Exercise the home and sleep clocks with an isolated Dial and a loopback-only HTTP fake.

The fixture launches the amd64 build used by run-dev.sh. Set DIAL_QT_BINARY to run a different local
build. The fake records the profile requests and controls their replies without running any actions.
"""

import json
import os
import socket
import subprocess
import sys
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
sys.path.insert(0, str(QT / "tests/sentry"))
from fake_sentry import parse_envelope  # noqa: E402

WIFI = "/api/v1/wifi/config"
LOAD = "/api/v1/profile/load"
START = "/api/v1/action/start"
BLOCKER = "/test/connection"
PROFILE = {"id": "fake-espresso", "name": "Fake espresso"}
SENTRY_MACHINE = {"serial": "SW239-LOCAL-FIXTURE", "image_version": "2026M0001-beta",
                  "image_build_channel": "beta", "firmware": "fixture-firmware"}


class FakeBackend(ThreadingHTTPServer):
    def __init__(self):
        self.idle_screen = "analog"
        self.gates = {}
        self.responses = {}
        self._events = []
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

    def events(self):
        with self._lock:
            return list(self._events)

    def receive_envelope(self, body):
        with self._lock:
            self._events.extend(item["event"] for item in parse_envelope(body)["items"]
                                if item["header"].get("type") == "event")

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

    def do_POST(self):
        if self.path != "/api/8/envelope/":
            return self.do_GET()
        self.server.receive_envelope(self.rfile.read(int(self.headers["Content-Length"])))
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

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
        env = {**os.environ, "DIAL_EXTERNAL_SERVICES": "0", "DIAL_SENTRY_DSN": "", "CONFIG_PATH": str(tmp_path)}
        if getattr(request, "param", None) == "sentry":
            backend.responses["/api/v1/machine"] = (200, json.dumps(SENTRY_MACHINE).encode(), 0)
            env.update(DIAL_SENTRY_DSN=f"http://0123456789abcdef0123456789abcdef@127.0.0.1:{backend.server_port}/8",
                       DIAL_SENTRY_DATABASE=str(tmp_path / "sentry"), DIAL_PERFORMANCE_DISABLE="1")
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


@pytest.mark.parametrize("isolated_dial", ["sentry"], indirect=True)
def test_idle_wifi_timeout_reports_once_until_a_valid_status_returns(isolated_dial):
    """Only a clock request that hits its local deadline should emit this warning.

    Api.getIdleWiFiStatus defines the five-second deadline. The prior generic console error had
    no dedicated Sentry warning. A healthy poll and a disconnected transport must not report one.
    Repeated deadlines and invalid Wi-Fi status do not re-arm the warning. The previous special
    filtering lost the serial needed to correlate the warning with a machine. Verify in the actual
    envelopes that standard machine tags survive and the Wi-Fi data and raw breadcrumb values do not.
    """
    screen, backend = isolated_dial
    assert js(screen, "Sentry.enabled") == "true", "This case requires a Dial build with Sentry"
    wait_for(lambda: js(screen, "Device.info && Device.info.serial") == SENTRY_MACHINE["serial"],
             "the Dial's device metadata")
    ssid, password, address = "SW239 fixture network", "SW239-fake-password", "192.0.2.57"
    breadcrumb = f'local fixture ssid="{ssid}" password={password} from {address}'
    js(screen, f"console.warn({json.dumps(breadcrumb)})")
    reply_ssid, reply_password, reply_address = "SW239 reply network", "SW239-reply-password", "192.0.2.58"
    wifi_data = {
        "config": {"apName": reply_ssid, "apPassword": reply_password},
        "status": {"connected": True, "connection_name": reply_ssid, "ips": [reply_address]},
    }
    wifi_reply = (200, json.dumps(wifi_data).encode(), 0)

    def message(event):
        return event.get("message", {}).get("formatted", "")

    def reports():
        return [event for event in backend.events() if message(event).startswith("Dial idle Wi-Fi status request")]

    def new_clock_poll():
        before = backend.count(WIFI)
        js(screen, "Idle.resetTimer()")
        screen.wait_for_route("profileHome")
        js(screen, "Idle.forceIdle()")
        screen.wait_for_route("idle")
        wait_for(lambda: backend.count(WIFI) > before, "the idle Wi-Fi GET")
        wait_for(lambda: js(screen, "Api._idleWiFiRequest === null") == "true", "the poll outcome")

    backend.responses[WIFI] = wifi_reply
    new_clock_poll()
    assert reports() == []
    backend.responses[WIFI] = (None, b"", 0)
    new_clock_poll()
    assert reports() == []
    del backend.responses[WIFI]

    blocked = backend.block(WIFI)
    new_clock_poll()
    wait_for(lambda: len(reports()) == 1, "the first Wi-Fi timeout warning")
    blocked.set()
    backend.responses[WIFI] = (200, b'{"status":{}}', 0)
    new_clock_poll()
    del backend.responses[WIFI]

    blocked = backend.block(WIFI)
    new_clock_poll()
    assert len(reports()) == 1
    blocked.set()
    backend.responses[WIFI] = wifi_reply
    new_clock_poll()

    backend.block(WIFI)
    new_clock_poll()
    wait_for(lambda: len(reports()) == 2, "a warning for the timeout after recovery")
    for event in reports():
        assert message(event) == "Dial idle Wi-Fi status request timed out after 5000 ms"
        assert event["level"] == "warning"
        assert event["fingerprint"] == ["dial-idle-wifi-status-timeout"]
        assert event["release"].startswith("meticulous-dial-qt@")
        assert event["environment"] == "production"
        tags = event["tags"]
        assert tags["dial-runtime"] == "qt"
        assert tags["dial-version"] == event["release"].split("@", 1)[1]
        assert tags["serial"] == SENTRY_MACHINE["serial"]
        assert tags["build-version"] == SENTRY_MACHINE["image_version"]
        assert tags["build-channel"] == SENTRY_MACHINE["image_build_channel"]
        assert any(crumb["message"] == 'local fixture ssid="[Filtered]" password=[Filtered] from [ip]'
                   for crumb in event["breadcrumbs"])
        assert set(event).isdisjoint({"user", "request", "server_name"})
        assert not event.get("extra") and "wifi" not in event.get("contexts", {})
        payload = json.dumps(event)
        assert all(value not in payload for value in (ssid, password, address,
                                                       reply_ssid, reply_password, reply_address))
    assert not any("timeout of 5000ms exceeded" in message(event) for event in backend.events())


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


def test_general_pool_times_out_stalled_wifi_and_stays_isolated_from_start(isolated_dial):
    """General timed GETs abort at their deadline and never block hold-to-start.

    A stalled GET /api/v1/wifi/config on the general pool (used by Known Wifis,
    Profiles, Settings, and OS status) rejects with timedOut=true instead of
    spinning indefinitely, and filling the general pool with six stalled
    requests cannot delay an isolated hold-to-start on profileHome.
    """
    screen, backend = isolated_dial
    release_wifi = backend.block(WIFI)
    release_blockers = backend.block(BLOCKER)

    js(screen, 'router.objectName = ""; Api.getWiFiStatus({ timeout: 500, pool: "general" })'
               '.catch(error => { router.objectName = JSON.stringify(error) }); "sent"')
    result = json.loads(wait_for(lambda: js(screen, "router.objectName"), "general Wi-Fi timeout", 4))
    assert result["status"] == 0
    assert result["timedOut"] is True
    assert backend.count(WIFI) == 1

    # Occupy all six connections in the general pool and verify hold-to-start
    # still uses its dedicated isolated manager without waiting.
    js(screen, f'for (let i = 0; i < 6; ++i) Api.get("{BLOCKER}?gen=" + i, '
               '{ timeout: 12000, pool: "general" }).catch(() => {})')
    wait_for(lambda: backend.count(BLOCKER) == 6, "six stalled general-pool requests", 3)

    screen.controls.hold(1.5)
    screen.wait_for_route("heating", timeout_s=4)
    assert backend.count(LOAD) == 1
    assert backend.count(START) == 1

    release_wifi.set()
    release_blockers.set()


def test_os_status_poll_deduplicates_while_in_flight(isolated_dial):
    """Repeated refreshOSStatus calls share one in-flight request instead of piling up."""
    screen, backend = isolated_dial
    os_path = "/api/v1/machine/OS_update_status"
    release_os = backend.block(os_path)
    before = backend.count(os_path)

    js(screen, "Device.refreshOSStatus(); Device.refreshOSStatus(); Device.refreshOSStatus(); 'ok'")
    wait_for(lambda: backend.count(os_path) == before + 1, "one in-flight OS status request", 3)
    time.sleep(0.3)
    assert backend.count(os_path) == before + 1

    release_os.set()
    wait_for(lambda: js(screen, "Device._fetchingOSStatus") == "false", "OS status settles", 3)
