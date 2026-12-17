"""The therapist portal in a real browser (Microsoft Edge, driven by Playwright),
talking to a real backend process, the real Firebase project and LiveKit Cloud.

A therapist signs in with password + authenticator code, sees a journal a
client shared, accepts the client's booking, opens the session room with the
browser's fake camera and microphone, waits for the client (a LiveKit
participant), writes notes during the call, ends it, reads the shared journal
and finds the note with search.

Runs headless; set EMPATHOS_HEADED=1 to watch it.
"""
from __future__ import annotations

import os
import re
import shutil
import socket
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx
import pytest

from app import video
from app.firebase import db
from scripts.live import Peer, share

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not video.configured(), reason="LiveKit isn't configured in api/.env"),
]
playwright = pytest.importorskip("playwright.sync_api", reason="pip install playwright (uses the installed Edge)")
NPX = shutil.which("npx")
if not NPX:
    pytest.skip("Node.js (npx) is needed to serve the portal", allow_module_level=True)

API_DIR = Path(__file__).resolve().parents[2]
PORTAL_DIR = API_DIR.parent / "therapist-portal"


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


def stop(proc: subprocess.Popen) -> None:
    if proc.poll() is None:
        if os.name == "nt":  # npx starts node as a child: end the whole tree
            subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True)
        else:
            proc.terminate()
        try:
            proc.wait(10)
        except subprocess.TimeoutExpired:
            proc.kill()


@pytest.fixture(scope="module")
def servers(tmp_path_factory):
    """The FastAPI backend, and a production build of the portal pointed at it
    (served with `vite preview`, so a dev server you have open isn't touched)."""
    api_port, web_port = free_port(), free_port()
    web = f"http://localhost:{web_port}"
    out = tmp_path_factory.mktemp("portal")
    env = {k: v for k, v in os.environ.items() if k not in ("EMPATHOS_UNIT_TESTS", "RATE_LIMITS")}
    build = subprocess.run([NPX, "vite", "build", "--outDir", str(out), "--emptyOutDir", "--logLevel", "error"],
                           cwd=PORTAL_DIR, env={**env, "VITE_API_URL": f"http://localhost:{api_port}"},
                           capture_output=True, text=True)
    assert build.returncode == 0, build.stdout[-2000:] + build.stderr[-2000:]
    backend = subprocess.Popen(
        [sys.executable, "-m", "uvicorn", "app.main:app", "--port", str(api_port)], cwd=API_DIR,
        env={**env, "RUN_SCHEDULER": "false", "CORS_ORIGINS": web},
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    portal = subprocess.Popen(
        [NPX, "vite", "preview", "--outDir", str(out), "--port", str(web_port), "--strictPort"], cwd=PORTAL_DIR,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        wait_http(f"http://localhost:{api_port}/health")
        wait_http(web)
        yield web
    finally:
        stop(portal)
        stop(backend)


@pytest.fixture(scope="module")
def world(live):
    admin = live.admin()
    t = live.therapist("Dr. Browser Test", "browser")
    live.verify(t, admin)
    sara = live.client("Sara")
    r = sara.rest.create(f"users/{sara.uid}/journals/jb1",
                         {"title": "After the mock exam", "text": "I thought it would go worse. Slept badly."},
                         server_time=["createdAt"])
    assert r.status_code == 200, r.text
    assert share(sara.rest, sara.uid, t.uid, "journal", "jb1").status_code == 200
    start = (datetime.now(timezone.utc) + timedelta(minutes=4)).replace(second=0, microsecond=0)
    sid = live.slot(t, start)
    r = live.api.post("/appointments", headers=sara.h, json={"therapistId": t.uid, "slotId": sid, "note": "Exam stress"})
    assert r.status_code == 201, r.text
    return {"t": t, "sara": sara, "aid": r.json()["appointmentId"], "live": live}


def wait_status(aid: str, status: str, timeout: float = 45) -> str:
    end = time.monotonic() + timeout
    cur = None
    while time.monotonic() < end:
        cur = db().document(f"appointments/{aid}").get().get("status")
        if cur == status:
            return cur
        time.sleep(1)
    return cur


def test_therapist_portal_end_to_end(servers, world, tmp_path):
    from playwright.sync_api import expect, sync_playwright

    t, sara, aid, live = world["t"], world["sara"], world["aid"], world["live"]
    errors: list[str] = []
    peer = Peer("sara-browser-test")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(
            channel="msedge", headless=not os.environ.get("EMPATHOS_HEADED"),
            args=["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream", "--mute-audio"])
        ctx = browser.new_context(permissions=["camera", "microphone"], viewport={"width": 1400, "height": 900})
        page = ctx.new_page()
        page.on("pageerror", lambda e: errors.append(str(e)))
        console: list[str] = []
        page.on("console", lambda m: console.append(f"{m.type}: {m.text}"[:400]))
        page.set_default_timeout(30_000)
        shots = Path(os.environ.get("EMPATHOS_SHOTS") or tmp_path)

        def snap(name):  # screens to look at after a run (EMPATHOS_SHOTS=<folder> keeps them)
            page.screenshot(path=str(shots / f"{name}.png"))
        expect.set_options(timeout=30_000)
        try:
            # ---- sign in: password, then the authenticator code
            page.goto(servers)
            page.get_by_label("Email").fill(t.email)
            page.get_by_role("textbox", name="Password").fill(t.pw)
            page.get_by_role("button", name="Continue").click()
            expect(page.get_by_role("heading", name="Enter your code")).to_be_visible()
            page.get_by_label("Digit 1").click()
            page.keyboard.type(t.fresh_code())

            # ---- dashboard: the shared journal and the waiting request
            expect(page.get_by_text("Shared with you this week")).to_be_visible()
            expect(page.get_by_text("After the mock exam").first).to_be_visible()
            snap("1-dashboard")

            # ---- accept the booking request
            page.get_by_role("link", name=re.compile("^Appointments")).click()
            page.get_by_role("tab", name=re.compile("^Requests")).click()
            row = page.locator("tr", has_text="Sara")
            expect(row.get_by_text("“Exam stress”")).to_be_visible()
            row.get_by_role("button", name="Accept").click()
            assert wait_status(aid, "Accepted", 20) == "Accepted"
            live.pay(aid, sara)

            # ---- open the session room and join with the browser's camera
            page.get_by_role("tab", name="Upcoming").click()
            page.locator(".srow", has_text="Sara").get_by_role("button", name=re.compile("^(Join|Open)$")).click()
            expect(page).to_have_url(re.compile(f"/session/{aid}$"))
            join = page.get_by_role("button", name="Join session")
            expect(join).to_be_enabled()
            join.click()
            expect(page.get_by_text("Waiting for Sara…")).to_be_visible()

            # ---- the client joins from "the app"
            r = live.api.post(f"/appointments/{aid}/join", headers=sara.h)
            assert r.status_code == 200, r.text
            peer.connect(r.json()["url"], r.json()["token"])
            expect(page.get_by_label("Sara's video")).to_be_visible()
            expect(page.get_by_text("Waiting for Sara…")).to_be_hidden()
            assert peer.wait_for(lambda: f"therapist-{t.uid}" in peer.remote()), "client can't see the therapist"
            assert peer.remote()[f"therapist-{t.uid}"] >= {"camera", "microphone"}
            assert wait_status(aid, "In progress") == "In progress"
            expect(page.get_by_text(re.compile(r"Connection: you .*Sara"))).to_be_visible()

            # ---- notes during the call (TipTap editor, autosaved and encrypted)
            editor = page.locator(".rn2 .ProseMirror")
            editor.click()
            page.keyboard.press("Control+End")
            page.keyboard.press("Enter")
            page.keyboard.type("Talked about exam stress before finals.")
            expect(page.locator(".rn2").get_by_role("status").filter(has_text="Encrypted · saved")).to_be_visible()
            snap("2-session-room")
            nid = db().document(f"appointments/{aid}").get().get("notebookId")
            pg = live.api.get(f"/notebooks/{nid}/pages/{aid}", headers=t.h).json()
            assert "Talked about exam stress before finals." in pg["content"], pg["content"]

            # ---- End is locked in the first 15 minutes (the no-show period)
            expect(page.get_by_role("button", name="End session", exact=True)).to_be_disabled()
            expect(page.get_by_text(re.compile("Sessions can't be ended in the first 15 minutes"))).to_be_visible()

            # ---- as if the session had started 20 minutes ago: ending early asks Sara; she says yes
            # in "the app", and the room closes for both
            now = datetime.now(timezone.utc)
            db().document(f"appointments/{aid}").update({"start": now - timedelta(minutes=20), "end": now + timedelta(minutes=30)})
            end = page.get_by_role("button", name="End session", exact=True)
            expect(end).to_be_enabled()
            end.click()
            dialog = page.get_by_role("dialog", name="End the session?")
            dialog.get_by_role("button", name="Ask Sara").click()
            expect(page.get_by_text("Waiting for Sara's answer…")).to_be_visible()
            r = live.api.post(f"/appointments/{aid}/end-answer", headers=sara.h, json={"agreed": True})
            assert r.status_code == 200, r.text
            expect(page.get_by_role("heading", name="Session ended")).to_be_visible()
            expect(page.get_by_text(re.compile("Sara.* agreed to end .* early"))).to_be_visible()
            snap("3-session-ended")
            assert peer.disconnected.wait(20), "the client is still in the room"
            assert wait_status(aid, "Completed", 10) == "Completed"

            # ---- shared records: the journal, read-only
            page.goto(f"{servers}/clients")
            row = page.locator("tr", has_text="Sara")
            expect(row.get_by_text("1 new journal")).to_be_visible()
            box = row.bounding_box()
            assert box and box["width"] > 900, f"clients table doesn't fill the card: {box}"
            row.click()
            page.get_by_role("tab", name=re.compile("^Shared journals")).click()
            expect(page.get_by_text("I thought it would go worse.")).to_have_count(2)  # the list and the open entry
            expect(page.get_by_text("Read-only")).to_be_visible()
            snap("4-shared-journal")

            # ---- find the note again
            page.goto(f"{servers}/notebooks")
            page.get_by_role("searchbox", name="Search notes").fill("finals")
            hit = page.get_by_role("link", name=re.compile("Session 1"))
            expect(hit).to_be_visible()
            expect(hit.locator("mark")).to_have_text(re.compile("finals", re.I))
            snap("5-search")

            page.get_by_role("button", name="Sign out").click()
            page.get_by_role("dialog", name="Sign out of EmpathOS?").get_by_role("button", name="Sign out").click()
            expect(page.get_by_role("heading", name="Sign in")).to_be_visible()
        except Exception:
            shot = tmp_path / "portal-failure.png"
            page.screenshot(path=str(shot), full_page=True)
            print(f"\nscreenshot: {shot}\nurl: {page.url}\npage errors: {errors}\nconsole:\n" + "\n".join(console[-25:]))
            raise
        finally:
            peer.close()
            ctx.close()
            browser.close()
    assert not errors, f"uncaught errors in the portal: {errors}"
    blocked = [c for c in console if "Content Security Policy" in c]
    assert not blocked, f"the security policy blocks something the portal needs: {blocked}"
