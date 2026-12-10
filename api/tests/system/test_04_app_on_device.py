"""The Android app on a real device (the tablet over USB, or the Pixel_4
emulator when nothing is plugged in), against a real backend process, the real
Firebase project and LiveKit Cloud.

The app (user-app/integration_test/booking_call_test.dart) signs up a new
client through its screens, finds the therapist, books their open time, waits
for the therapist to accept, pays (demo), passes the pre-call check, waits in the waiting
room and sees the therapist's video, reviews the session once the therapist ends
it, and finds both updates in its notifications list. This test plays the
therapist through the API and joins the call as a
LiveKit participant with a synthetic camera and microphone.

Needs Flutter (on PATH, or FLUTTER_ROOT) and adb. The device must be unlocked
and online. The first build takes several minutes (Gradle).

Run from api/:   .venv\\Scripts\\python -m pytest tests/system/test_04_app_on_device.py -v -s
"""
from __future__ import annotations

import os
import queue
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx
import pytest

from app import video
from app.firebase import db, fb_auth
from scripts.live import Peer

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not video.configured(), reason="LiveKit isn't configured in api/.env"),
]

API_DIR = Path(__file__).resolve().parents[2]
APP_DIR = API_DIR.parent / "user-app"
PACKAGE = "com.empathos.app"
SDK = Path(os.environ.get("ANDROID_HOME") or Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk")


def _tool(name: str, *fallbacks: Path) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    return next((str(p) for p in fallbacks if p.is_file()), None)


FLUTTER = _tool("flutter", *(Path(os.environ["FLUTTER_ROOT"]) / "bin" / f for f in ("flutter.bat", "flutter"))
                if os.environ.get("FLUTTER_ROOT") else ())
ADB = _tool("adb", SDK / "platform-tools" / "adb.exe", SDK / "platform-tools" / "adb")
EMULATOR = SDK / "emulator" / ("emulator.exe" if os.name == "nt" else "emulator")

if not FLUTTER:
    pytest.skip("Flutter isn't installed (put flutter on PATH or set FLUTTER_ROOT)", allow_module_level=True)
if not ADB:
    pytest.skip("adb isn't installed (Android SDK platform-tools)", allow_module_level=True)


# ---------------------------------------------------------------- helpers
def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def wait_http(url: str, timeout: float = 60) -> None:
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            if httpx.get(url, timeout=2).status_code < 500:
                return
        except httpx.HTTPError:
            pass
        time.sleep(0.5)
    raise RuntimeError(f"{url} didn't start")


def stop(proc: subprocess.Popen | None) -> None:
    if proc is None or proc.poll() is not None:
        return
    if os.name == "nt":  # flutter.bat starts dart and gradle: end the whole tree
        subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True)
    else:
        proc.terminate()
    try:
        proc.wait(15)
    except subprocess.TimeoutExpired:
        proc.kill()


def adb(serial: str, *args: str, timeout: float = 30) -> subprocess.CompletedProcess:
    return subprocess.run([ADB, "-s", serial, *args], capture_output=True, text=True, timeout=timeout)


def attached() -> list[str]:
    out = subprocess.run([ADB, "devices"], capture_output=True, text=True, timeout=30).stdout
    return [line.split()[0] for line in out.splitlines()[1:] if line.strip().endswith("\tdevice")]


@pytest.fixture(scope="module")
def device():
    """The plugged-in device (a real tablet before an emulator), or the Pixel_4
    emulator started headless when nothing is attached."""
    serials = attached()
    real = [s for s in serials if not s.startswith("emulator-")]
    if real or serials:
        yield (real or serials)[0]
        return
    if not EMULATOR.is_file():
        pytest.skip("no Android device attached and no emulator installed")
    avd = os.environ.get("EMPATHOS_AVD", "Pixel_4")
    emu = subprocess.Popen([str(EMULATOR), "-avd", avd, "-no-window", "-no-boot-anim", "-no-snapshot-save",
                            "-camera-front", "emulated", "-camera-back", "emulated"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    serial = None
    try:
        end = time.monotonic() + 300
        while time.monotonic() < end and serial is None:
            time.sleep(3)
            for s in attached():
                if s.startswith("emulator-") and adb(s, "shell", "getprop", "sys.boot_completed").stdout.strip() == "1":
                    serial = s
        if serial is None:
            pytest.fail(f"the {avd} emulator didn't boot in 5 minutes")
        yield serial
    finally:
        if serial:
            adb(serial, "emu", "kill")
        stop(emu)


@pytest.fixture(scope="module")
def backend(device):
    """The FastAPI backend, reachable from the device as http://localhost:<port>
    through `adb reverse` (the same way you run it by hand)."""
    port = free_port()
    env = {k: v for k, v in os.environ.items() if k != "EMPATHOS_UNIT_TESTS"}
    proc = subprocess.Popen([sys.executable, "-m", "uvicorn", "app.main:app", "--port", str(port)], cwd=API_DIR,
                            env={**env, "RUN_SCHEDULER": "false"},
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        wait_http(f"http://localhost:{port}/health")
        r = adb(device, "reverse", f"tcp:{port}", f"tcp:{port}")
        assert r.returncode == 0, r.stderr
        yield port
    finally:
        adb(device, "reverse", "--remove", f"tcp:{port}")
        stop(proc)


class AppRun:
    """`flutter test integration_test/...` on the device, following its
    "E2E: <step>" lines."""

    def __init__(self, cmd: list[str], env: dict):
        self.lines: list[str] = []
        self.steps: dict[str, str] = {}
        self._new = queue.Queue()
        self.proc = subprocess.Popen(cmd, cwd=APP_DIR, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     text=True, encoding="utf-8", errors="replace", bufsize=1)
        self._reader = threading.Thread(target=self._read, daemon=True)
        self._reader.start()

    def _read(self):
        for line in self.proc.stdout:
            line = line.rstrip()
            self.lines.append(line)
            if os.environ.get("EMPATHOS_APP_LOG"):
                try:
                    print("  app |", line, flush=True)
                except UnicodeEncodeError:  # Flutter prints "√ Built"; a cp1252 console or log file can't
                    print("  app |", line.encode("ascii", "replace").decode(), flush=True)
            m = re.search(r"E2E: (\S+)\s*(.*)$", line)
            if m:
                self.steps[m.group(1)] = m.group(2).strip()
                self._new.put(m.group(1))
        self._new.put(None)  # the process ended

    def wait(self, step: str, timeout: float) -> str:
        end = time.monotonic() + timeout
        while step not in self.steps:
            left = end - time.monotonic()
            if left <= 0:
                raise AssertionError(f"the app didn't reach '{step}' in {timeout:.0f}s\n{self.tail()}")
            try:
                if self._new.get(timeout=min(left, 5)) is None and step not in self.steps:
                    raise AssertionError(f"the app test ended before '{step}'\n{self.tail()}")
            except queue.Empty:
                pass
        return self.steps[step]

    def tail(self, n: int = 60) -> str:
        return "\n".join(self.lines[-n:])


def keep_device_ready(serial: str, done: threading.Event) -> None:
    """Grant camera and microphone once the app is installed (no permission
    dialogs to tap), and keep the screen awake until the test ends: test taps
    don't count as user activity, so a short screen timeout would otherwise
    turn the screen off (and stop the app drawing) once the call's wakelock
    is released for the rating screen."""
    perms = ("android.permission.CAMERA", "android.permission.RECORD_AUDIO", "android.permission.BLUETOOTH_CONNECT")
    while not done.is_set():
        for p in perms:
            try:
                adb(serial, "shell", "pm", "grant", PACKAGE, p, timeout=10)
            except subprocess.TimeoutExpired:
                pass
        try:
            adb(serial, "shell", "input", "keyevent", "KEYCODE_WAKEUP", timeout=10)
        except subprocess.TimeoutExpired:
            pass
        done.wait(4)


def wait_status(aid: str, status: str, timeout: float = 45, poke=None) -> str | None:
    end = time.monotonic() + timeout
    cur = None
    while time.monotonic() < end:
        if poke:
            poke()
        cur = db().document(f"appointments/{aid}").get().get("status")
        if cur == status:
            return cur
        time.sleep(1.5)
    return cur


# ---------------------------------------------------------------- the test
def test_app_books_and_holds_a_video_session(live, device, backend):
    admin = live.admin()
    name = f"Dr. App Test {secrets.token_hex(3)}"
    t = live.therapist(name, "apptherapist")
    live.verify(t, admin)
    # Only the time this test adds should be bookable.
    for s in db().collection(f"therapists/{t.uid}/availability").stream():
        s.reference.delete()

    email, password = live._email("appuser"), "Sys-" + secrets.token_urlsafe(12)
    adb(device, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb(device, "shell", "wm", "dismiss-keyguard")
    env = {k: v for k, v in os.environ.items() if k != "EMPATHOS_UNIT_TESTS"}
    run = AppRun([FLUTTER, "test", "integration_test/booking_call_test.dart", "-d", device,
                  f"--dart-define=API_URL=http://localhost:{backend}",
                  f"--dart-define=E2E_EMAIL={email}",
                  f"--dart-define=E2E_PASSWORD={password}",
                  f"--dart-define=E2E_THERAPIST={name}"], env)
    ready_done = threading.Event()
    threading.Thread(target=keep_device_ready, args=(device, ready_done), daemon=True).start()
    peer = Peer("therapist-on-device-test")
    uid = None
    try:
        # ---- the app is built, installed and running; the client signed up
        uid = run.wait("signed-up", 20 * 60).split()[0]
        live.users.append(uid)
        live.paths.append(f"users/{uid}")
        claims = fb_auth().get_user(uid).custom_claims or {}
        assert claims.get("role") == "user", claims

        # ---- the therapist's open time, starting in 6 minutes (Join opens 10 before)
        start = (datetime.now(timezone.utc) + timedelta(minutes=6)).replace(second=0, microsecond=0)
        sid = live.slot(t, start)

        # ---- the request arrives as Pending, with a public slot that doesn't name the client
        run.wait("requested", 5 * 60)
        mine = list(db().collection("appointments").where("userId", "==", uid).stream())
        assert len(mine) == 1, [m.to_dict() for m in mine]
        aid, a = mine[0].id, mine[0].to_dict()
        assert a["status"] == "Pending" and a["slotId"] == sid and a["therapistId"] == t.uid, a
        assert a["userDisplayName"] == "App Tester", a
        slot = db().document(f"therapists/{t.uid}/availability/{sid}").get().to_dict()
        assert slot["booked"] is True and "bookedBy" not in slot and uid not in str(slot), slot

        # ---- the therapist accepts; the open session updates live, the app pays and Join opens
        # (the app checks its notifications list at the end)
        r = live.api.post(f"/appointments/{aid}/accept", headers=t.h)
        assert r.status_code == 200, r.text
        run.wait("booked", 4 * 60)
        paid = live.appt(aid)
        assert paid["status"] in ("Confirmed", "Ready") and paid["paidAt"], paid
        run.wait("joining", 2 * 60)

        # ---- the client waits; the therapist joins and both see each other
        run.wait("waiting-room", 2 * 60)
        assert wait_status(aid, "Ready", 30) == "Ready"
        r = live.api.post(f"/appointments/{aid}/join", headers=t.h)
        assert r.status_code == 200, r.text
        peer.connect(r.json()["url"], r.json()["token"])
        client = f"user-{uid}"
        assert peer.wait_for(lambda: client in peer.remote(), 60), f"the therapist can't see the client\n{run.tail()}"
        assert peer.wait_for(lambda: peer.remote().get(client, set()) >= {"camera", "microphone"}, 60), \
            f"the client's camera and microphone didn't arrive: {peer.remote()}\n{run.tail()}"
        run.wait("in-call", 2 * 60)

        def presence():
            live.api.post(f"/appointments/{aid}/presence", headers=t.h)

        assert wait_status(aid, "In progress", 60, poke=presence) == "In progress"

        # ---- the therapist wants to end early. The first 15 minutes can't be ended, so the session is moved
        # to have started 20 minutes ago; then the app asks the client in the call, the client says yes,
        # the room closes and the app asks for a rating
        r = live.api.post(f"/appointments/{aid}/end", headers=t.h)
        assert r.status_code == 409 and "first 15 minutes" in r.text, r.text
        now = datetime.now(timezone.utc)
        db().document(f"appointments/{aid}").update({"start": now - timedelta(minutes=20), "end": now + timedelta(minutes=30)})
        r = live.api.post(f"/appointments/{aid}/end", headers=t.h)
        assert r.status_code == 200 and r.json()["status"] == "asked", r.text
        run.wait("end-asked", 2 * 60)
        assert peer.disconnected.wait(60), "the room didn't close after the client said yes"
        run.wait("rating", 3 * 60)
        run.wait("rated", 2 * 60)
        run.wait("notifications", 2 * 60)
        assert run.proc.wait(5 * 60) == 0, run.tail()
        done = live.appt(aid)
        assert done["status"] == "Completed" and done["rating"] == 5, done
        assert done["endRequest"]["state"] == "agreed" and done["earlyEnd"]["state"] == "agreed", done
        assert done["money"]["payout"] == done["fee"], done["money"]
        reviews = [r.to_dict() for r in db().collection(f"therapists/{t.uid}/reviews").stream()]
        assert [(r["stars"], r["text"]) for r in reviews] == [(5, "Listened with care.")], reviews
        assert done.get("userJoinedAt") and done.get("therapistJoinedAt"), done
        kinds = {n["type"] for n in live.notes_for(uid)}
        assert {"booking_accepted", "session_ended"} <= kinds, kinds
    finally:
        ready_done.set()
        peer.close()
        stop(run.proc)
        if uid is None:  # the marker was missed: find the account by its email
            try:
                u = fb_auth().get_user_by_email(email)
                live.users.append(u.uid)
                live.paths.append(f"users/{u.uid}")
            except Exception:
                pass
