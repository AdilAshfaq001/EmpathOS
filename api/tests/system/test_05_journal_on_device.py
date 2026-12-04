"""The journal on a real device (design doc v2, sections 3.9 and 3.13), against
the real Firebase project, a real backend process and Gemini.

The app (user-app/integration_test/journal_test.dart) signs in as a client whose
booking a verified therapist accepted, reads the journal privacy notice, writes
an entry shared with the therapist, sees Gemini's topics on it, writes three
entries with the network off, stops sharing, shares again and deletes the entry.
This test plays the therapist through the API, turns the device's network off
and back on over adb (and restores it as it was), and checks Firestore.

Acceptance checks covered: an offline save uploads once per entry (3.9 AC 2,
FR7.8, FR7.9); delete removes the entry and the therapist's access (FR7.7); a
therapist reads only what is actively shared (3.13).

Needs Flutter (on PATH, or FLUTTER_ROOT), adb, a device and GEMINI_API_KEY in
api/.env (without the key, the topics step is skipped by the backend and the
test fails there).

Run from api/:   .venv\\Scripts\\python -m pytest tests/system/test_05_journal_on_device.py -v -s
"""
from __future__ import annotations

import os
import secrets
import threading
import time
from datetime import datetime, timedelta, timezone

import pytest

from app import topics
from app.config import get_settings
from app.firebase import SERVER_TIMESTAMP, db, fb_auth
from app.routers.clients import share_id
from scripts.live import h, id_token
from tests.system.test_04_app_on_device import (  # noqa: F401 (device and backend are fixtures)
    FLUTTER, AppRun, adb, backend, device, keep_device_ready, stop)

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not get_settings().gemini_api_key, reason="GEMINI_API_KEY isn't set in api/.env"),
]

TITLE = "After the mock exam"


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

        # ---- the shared entry: written by the app as the rules allow, readable by the therapist
        run.wait("shared", 3 * 60)
        snaps = until(lambda: list(db().collection(f"users/{uid}/journals").where("title", "==", TITLE).stream()),
                      "the entry on the server")
        assert len(snaps) == 1
        jid, e = snaps[0].id, snaps[0].to_dict()
        assert e["clientId"] == jid and e["source"] == "text" and e["version"] == 1, e
        sh = until(lambda: (db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().to_dict() or {})
                   if journal(jid).status_code == 200 else None, "the therapist reading the shared entry")
        assert sh["revokedAt"] is None and sh["userId"] == uid
        assert journal(jid).json()["text"].startswith("I thought the mock exam")

        # ---- Gemini's topics (the app asked; if Gemini was busy, ask again like the sweep would)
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
        run.wait("topics", 3 * 60)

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

        # ---- stop sharing: the therapist loses the entry
        run.wait("unshared", 3 * 60)
        until(lambda: journal(jid).status_code == 404, "the therapist losing access")
        assert db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().get("revokedAt")
        confirm("unshared")

        # ---- share again, then delete: the entry and the therapist's access go
        run.wait("reshared", 3 * 60)
        until(lambda: journal(jid).status_code == 200, "the therapist reading it again")
        confirm("reshared")
        run.wait("deleted", 3 * 60)
        until(lambda: not db().document(f"users/{uid}/journals/{jid}").get().exists, "the entry deleted")
        assert journal(jid).status_code == 404
        assert db().document(f"shares/{share_id(uid, t.uid, 'journal', jid)}").get().get("revokedAt")
        confirm("deleted")
        assert run.proc.wait(5 * 60) == 0, run.tail()
    finally:
        net.restore()
        awake.set()
        stop(run.proc)
