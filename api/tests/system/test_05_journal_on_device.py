"""The Journal module on a real device (Journal spec, and design doc v2 sections
3.9 and 3.13), against the real Firebase project, a real backend process and
Gemini.

The app (user-app/integration_test/journal_test.dart) signs in as a client whose
booking a verified therapist accepted, reads the journal privacy notice, writes
a formatted entry with two photos and a Gemini writing prompt, shared with the
therapist; sees Gemini's topics in Insights; writes three entries with the
network off; bookmarks and searches; stops sharing, then shares two entries at
once from Select mode; exports PDFs to a folder chosen in Android's folder
picker; locks the journal with a PIN;
and deletes the entry. This test plays the therapist through the API, turns the
device's network off and back on over adb (and restores it as it was), opens
the PIN reset link in a headless browser (as the client would from the email),
chooses the export folder in the picker (through uiautomator), and checks
Firestore and the exported files.

Acceptance checks covered: an offline save uploads once per entry (3.9 AC 2,
FR7.8, FR7.9); delete removes the entry, its photos and the therapist's access
(FR7.7); a therapist reads only what is actively shared, with its formatting
and photos (3.13).

Needs Flutter (on PATH, or FLUTTER_ROOT), adb, a device and GEMINI_API_KEY in
api/.env (without the key, the topics step is skipped by the backend and the
test fails there).

Run from api/:   .venv\\Scripts\\python -m pytest tests/system/test_05_journal_on_device.py -v -s
"""
from __future__ import annotations

import os
import re
import secrets
import threading
import time
from datetime import datetime, timedelta, timezone

import pytest

from app import topics
from app.config import get_settings
from app.firebase import SERVER_TIMESTAMP, db, fb_auth
from firebase_admin import auth as admin_auth
from app.routers.clients import share_id
from scripts.live import h, id_token
from tests.system.test_04_app_on_device import (  # noqa: F401 (device and backend are fixtures)
    FLUTTER, AppRun, adb, backend, device, keep_device_ready, stop)

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not get_settings().gemini_api_key, reason="GEMINI_API_KEY isn't set in api/.env"),
]

TITLE = "After the mock exam"
PIN_RESET_URL = "https://empathos-pin-reset.web.app/"


def open_reset_link(link: str) -> str:
    """Opens the emailed PIN reset link in headless Edge, as the client would
    (through Firebase's action page, which sends it on to the reset site), and
    returns the page once it shows its result."""
    from playwright.sync_api import sync_playwright
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="msedge", headless=True)
        try:
            page = browser.new_page()
            page.goto(link)
            page.wait_for_selector("#done:not([hidden]), #failed:not([hidden]), #ask:not([hidden])",
                                   timeout=60_000)
            return page.content()
        finally:
            browser.close()


def tap_text(serial: str, label: str, timeout: float = 60) -> None:
    """Taps the on-screen control whose text (or description) is [label], in
    any app (here Android's folder picker), found through uiautomator."""
    end = time.monotonic() + timeout
    xml = ""
    while time.monotonic() < end:
        adb(serial, "shell", "uiautomator", "dump", "/sdcard/window.xml")
        xml = adb(serial, "shell", "cat", "/sdcard/window.xml").stdout
        for node in re.findall(r"<node [^>]*>", xml):
            words = re.findall(r'(?:text|content-desc)="([^"]*)"', node)
            if any(w.strip().lower() == label for w in words) and 'enabled="true"' in node:
                x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups())
                adb(serial, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
                time.sleep(1)
                return
        time.sleep(1)
    texts = re.findall(r'text="([^"]+)"', xml)
    raise AssertionError(f"'{label}' never appeared on screen; saw {texts}")


class Network:
    """Turns the device's Wi-Fi and mobile data off, and puts them back as they were."""

    def __init__(self, serial: str):
        self.serial = serial
        g = lambda k: adb(serial, "shell", "settings", "get", "global", k).stdout.strip()  # noqa: E731
        self.was = {"wifi": g("wifi_on") != "0", "data": g("mobile_data") == "1"}

    def off(self):
        adb(self.serial, "shell", "svc", "wifi", "disable")
        adb(self.serial, "shell", "svc", "data", "disable")

    def restore(self):
        if self.was["wifi"]:
            adb(self.serial, "shell", "svc", "wifi", "enable")
        if self.was["data"]:
            adb(self.serial, "shell", "svc", "data", "enable")


def until(check, what: str, timeout: float = 60, every: float = 2):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        got = check()
        if got:
            return got
        time.sleep(every)
    raise AssertionError(f"timed out waiting for {what}")


def test_journal_on_device(live, device, backend):
    admin = live.admin()
    name = f"Dr. Journal Test {secrets.token_hex(3)}"
    t = live.therapist(name, "journaltherapist")
    live.verify(t, admin)

    # A client with a password (the app signs in), whose booking the therapist accepted.
    email, password = live._email("journaluser"), "Sys-" + secrets.token_urlsafe(12)
    u = fb_auth().create_user(email=email, password=password, display_name="Journal Tester")
    live.users.append(u.uid)
    live.paths.append(f"users/{u.uid}")
    r = live.api.post("/users/me/init", headers=h(id_token(u.uid)), json={"displayName": "Journal Tester"})
    assert r.status_code == 200, r.text
    uid = u.uid
    start = datetime.now(timezone.utc) + timedelta(days=2)
    ref = db().collection("appointments").document()
    ref.set({"userId": uid, "userDisplayName": "Journal Tester", "therapistId": t.uid, "therapistName": name,
             "slotId": f"sys-{ref.id}", "start": start, "end": start + timedelta(minutes=50), "mode": "online",
             "status": "Confirmed", "confirmedAt": datetime.now(timezone.utc), "note": "", "roomName": None})

    def journal(jid):
        return live.api.get(f"/clients/{uid}/journals/{jid}", headers=t.h)

    def confirm(step):
        db().document(f"users/{uid}/e2e/{step}").set({"at": SERVER_TIMESTAMP})

    net = Network(device)
    adb(device, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb(device, "shell", "wm", "dismiss-keyguard")
    env = {k: v for k, v in os.environ.items() if k != "EMPATHOS_UNIT_TESTS"}
    run = AppRun([FLUTTER, "test", "integration_test/journal_test.dart", "-d", device,
                  f"--dart-define=API_URL=http://localhost:{backend}",
                  f"--dart-define=E2E_EMAIL={email}",
                  f"--dart-define=E2E_PASSWORD={password}",
                  f"--dart-define=E2E_THERAPIST={name}"], env)
    awake = threading.Event()
    threading.Thread(target=keep_device_ready, args=(device, awake), daemon=True).start()
    try:
        assert run.wait("signed-in", 20 * 60).split()[0] == uid
        run.wait("notice", 3 * 60)
        consent = until(lambda: db().document(f"users/{uid}/consents/journal").get().to_dict(),
                        "the privacy notice record")  # it uploads in the background
        assert consent["granted"] is True and consent["revokedAt"] is None, consent

        # ---- the shared entry: formatted, two photos, a prompt; readable by the therapist
        question = run.wait("prompt", 5 * 60)
        run.wait("shared", 3 * 60)
        snaps = until(lambda: list(db().collection(f"users/{uid}/journals").where("title", "==", TITLE).stream()),
                      "the entry on the server")
        assert len(snaps) == 1
        jid = snaps[0].id
        e = until(lambda: (lambda d: d if len(d.get("photos") or []) == 2 else None)(
            db().document(f"users/{uid}/journals/{jid}").get().to_dict()), "the entry with its photos")
        assert e["clientId"] == jid and e["source"] == "text" and e["version"] == 1, e
        assert e["bookmarked"] is False
        assert "• Walk with Hira" in e["text"] and question in e["text"], e["text"]
        assert '"k":"b"' in e["body"] and '"Walk with Hira","b"' in e["body"], e["body"]  # bulleted, bold
        pids = [p["id"] for p in e["photos"]]
        for p in e["photos"]:
            assert isinstance(p["thumb"], bytes) and len(p["thumb"]) < 40_000 and p["w"] <= 1600
        photo_docs = until(lambda: [d for d in (db().document(f"users/{uid}/journals/{jid}/photos/{pid}").get()
                                                for pid in pids) if d.exists] or None, "the photos uploaded")
        until(lambda: len([1 for pid in pids if db().document(f"users/{uid}/journals/{jid}/photos/{pid}")
                          .get().exists]) == 2, "both photos uploaded")
        for pid in pids:
            data = db().document(f"users/{uid}/journals/{jid}/photos/{pid}").get().to_dict()["data"]
            assert data[:2] == b"\xff\xd8" and len(data) <= 900 * 1024
        assert photo_docs
        prompts_ok = db().document(f"users/{uid}/consents/journalPrompts").get().to_dict()
        assert prompts_ok["granted"] is True, prompts_ok
        sh = until(lambda: (db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().to_dict() or {})
                   if journal(jid).status_code == 200 else None, "the therapist reading the shared entry")
        assert sh["revokedAt"] is None and sh["userId"] == uid
        j = journal(jid).json()
        assert j["text"].startswith("I thought the mock exam") and j["body"] == e["body"]
        assert [p["id"] for p in j["photos"]] == pids
        r = live.api.get(f"/clients/{uid}/journals/{jid}/photos/{pids[0]}", headers=t.h)
        assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg" and r.content[:2] == b"\xff\xd8"
        print("  prompt:", question)

        # ---- Gemini's topics, from the text and the photos (ask again like the sweep would if busy)
        def analysed():
            d = db().document(f"users/{uid}/journals/{jid}").get().to_dict()
            if d.get("analysisStatus") == "pending":
                topics.analyze(uid, jid)
                d = db().document(f"users/{uid}/journals/{jid}").get().to_dict()
            return d if d.get("analysisStatus") == "done" else None

        d = until(analysed, "topics from Gemini", 150, every=10)
        found = d["topics"]["stressors"] + d["topics"]["events"]
        assert found and all(len(x) <= topics.MAX_CHARS for x in found), d["topics"]
        insights = journal(jid).json()["insights"]
        assert insights["stressors"] + insights["events"] == found, insights
        print("  topics:", d["topics"]["stressors"], d["topics"]["events"])
        confirm("topics")
        run.wait("insights", 4 * 60)

        # ---- three entries written offline appear once each after reconnecting (3.9 AC 2)
        run.wait("ready-offline", 2 * 60)
        net.off()
        try:
            run.wait("drafts-written", 4 * 60)
            offline = [s for s in db().collection(f"users/{uid}/journals").stream()
                       if s.to_dict().get("title", "").startswith("Offline")]
            assert offline == [], "entries reached the server while the device was offline"
        finally:
            net.restore()
        run.wait("uploaded", 5 * 60)
        offline = [s.to_dict() | {"id": s.id} for s in db().collection(f"users/{uid}/journals").stream()
                   if s.to_dict().get("title", "").startswith("Offline")]
        assert sorted(x["title"] for x in offline) == ["Offline 1", "Offline 2", "Offline 3"], offline
        assert all(x["clientId"] == x["id"] for x in offline)
        offline1 = next(x["id"] for x in offline if x["title"] == "Offline 1")

        # ---- a bookmark is saved, and isn't an edit
        run.wait("bookmarked", 3 * 60)
        b = until(lambda: (lambda d: d if d.get("bookmarked") else None)(
            db().document(f"users/{uid}/journals/{jid}").get().to_dict()), "the bookmark")
        assert b["version"] == 1 and b.get("editedAt") is None

        # ---- stop sharing: the therapist loses the entry
        run.wait("unshared", 3 * 60)
        until(lambda: journal(jid).status_code == 404, "the therapist losing access")
        assert db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().get("revokedAt")
        assert live.api.get(f"/clients/{uid}/journals/{jid}/photos/{pids[0]}", headers=t.h).status_code == 404
        confirm("unshared")

        # ---- Select mode shares two entries at once
        run.wait("reshared", 3 * 60)
        until(lambda: journal(jid).status_code == 200 and journal(offline1).status_code == 200,
              "the therapist reading both")
        confirm("reshared")

        # ---- export: Android's folder picker asks where; one PDF per entry in
        # "<chosen folder>/EmpathOS Journal <date>"
        run.wait("export-picker", 3 * 60)
        # (/sdcard is a link, hence the trailing slash; folders already there are the person's own)
        exports = lambda: {line.strip() for line in adb(  # noqa: E731
            device, "shell", "find /sdcard/ -maxdepth 4 -type d -name 'EmpathOS Journal *'").stdout.splitlines()
            if line.strip()}
        before = exports()
        tap_text(device, "use this folder")
        tap_text(device, "allow")
        run.wait("exported", 3 * 60)
        made = sorted(exports() - before)
        assert len(made) == 1, (made, before)
        path = made[0]
        files = adb(device, "shell", f"ls '{path}'").stdout.splitlines()
        pdfs = sorted(f.strip() for f in files if f.strip().endswith(".pdf"))
        for want in [f"{TITLE}.pdf", "Offline 1.pdf", "Offline 2.pdf", "Offline 3.pdf"]:
            assert want in pdfs, pdfs
        size = adb(device, "shell", f"stat -c %s '{path}/{TITLE}.pdf'").stdout.strip()
        assert int(size) > 20_000, size  # it carries the two photos
        print("  exported:", path, pdfs)
        adb(device, "shell", f"rm -r '{path}'")  # only the folder this test made
        confirm("exported")

        # ---- the PIN lock: stored only as a salted hash
        run.wait("locked", 4 * 60)
        lock = until(lambda: db().document(f"users/{uid}/private/journalLock").get().to_dict(), "the lock")
        assert lock["digits"] == 4 and lock["iterations"] == 20000 and lock["salt"] and lock["hash"]
        assert "1357" not in repr(lock)

        # ---- Forgot PIN: the emailed link opens the reset page, which removes the PIN
        url = f"{PIN_RESET_URL}?uid={uid}&email={email}"
        link = admin_auth.generate_sign_in_with_email_link(
            email, admin_auth.ActionCodeSettings(url=url, handle_code_in_app=True))
        page = open_reset_link(link)
        assert re.search(r'<section id="done"(?! hidden)', page), page[-2000:]
        assert "Your journal PIN was removed" in page
        after = db().document(f"users/{uid}/private/journalLock").get().to_dict()
        assert after is None or (not after.get("hash") and after.get("resetAt")), after
        run.wait("reset-seen", 4 * 60)
        until(lambda: not db().document(f"users/{uid}/private/journalLock").get().exists,
              "the app clearing the reset note")
        assert open_reset_link(link).count('<section id="failed"') == 1  # a used link doesn't work again

        # ---- delete: the entry, its photos and the therapist's access go
        run.wait("deleted", 3 * 60)
        until(lambda: not db().document(f"users/{uid}/journals/{jid}").get().exists, "the entry deleted")
        for pid in pids:
            assert not db().document(f"users/{uid}/journals/{jid}/photos/{pid}").get().exists
        assert journal(jid).status_code == 404
        assert db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().get("revokedAt")
        confirm("deleted")
        assert run.proc.wait(5 * 60) == 0, run.tail()
    finally:
        net.restore()
        awake.set()
        stop(run.proc)
