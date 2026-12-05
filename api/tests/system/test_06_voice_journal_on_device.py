"""A spoken journal entry on a real device (design doc v2, section 3.9, FR7.2–7.4),
with the real speech engine (Deepgram Nova-3, streamed through the backend), the
real Firebase project, a real backend process and Gemini. It uses Deepgram credit.

The app (user-app/integration_test/voice_journal_test.dart) signs in, reads the
journal notice and the notice about speaking, and "speaks" an entry: a test
can't talk into the microphone, so a recording (tests/system/data/spoken_entry.wav,
made with Windows' built-in voice) plays through the same path in real time.
The client checks the words in the editor, fixes one and saves. This test
grants the microphone, pushes the recording, then checks Firestore: the entry is
text with source "voice", and gets Gemini's topics; no audio file is left in
the app's storage.

Needs Flutter (on PATH, or FLUTTER_ROOT), adb, a device, and GEMINI_API_KEY and DEEPGRAM_API_KEY in api/.env.

Run from api/:   .venv\\Scripts\\python -m pytest tests/system/test_06_voice_journal_on_device.py -v -s
"""
from __future__ import annotations

import os
import secrets
import threading
import time
from pathlib import Path

import pytest

from app import topics
from app.config import get_settings
from app.firebase import SERVER_TIMESTAMP, db, fb_auth
from scripts.live import h, id_token
from tests.system.test_04_app_on_device import (  # noqa: F401 (device and backend are fixtures)
    FLUTTER, PACKAGE, AppRun, adb, backend, device, keep_device_ready, stop)

pytestmark = [
    pytest.mark.system,
    pytest.mark.skipif(not get_settings().gemini_api_key, reason="GEMINI_API_KEY isn't set in api/.env"),
    pytest.mark.skipif(not get_settings().deepgram_api_key, reason="DEEPGRAM_API_KEY isn't set in api/.env"),
]

RECORDING = Path(__file__).parent / "data" / "spoken_entry.wav"
DEVICE_DIR = f"/sdcard/Android/data/{PACKAGE}/files/e2e"
AUDIO = (".wav", ".pcm", ".m4a", ".aac", ".3gp", ".amr", ".ogg", ".opus", ".mp3", ".flac")


def until(check, what: str, timeout: float = 60, every: float = 2):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        got = check()
        if got:
            return got
        time.sleep(every)
    raise AssertionError(f"timed out waiting for {what}")


def test_spoken_entry_on_device(live, device, backend):
    email, password = live._email("voiceuser"), "Sys-" + secrets.token_urlsafe(12)
    u = fb_auth().create_user(email=email, password=password, display_name="Voice Tester")
    live.users.append(u.uid)
    live.paths.append(f"users/{u.uid}")
    r = live.api.post("/users/me/init", headers=h(id_token(u.uid)), json={"displayName": "Voice Tester"})
    assert r.status_code == 200, r.text
    uid = u.uid

    def confirm(step):
        db().document(f"users/{uid}/e2e/{step}").set({"at": SERVER_TIMESTAMP})

    adb(device, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    adb(device, "shell", "wm", "dismiss-keyguard")
    env = {k: v for k, v in os.environ.items() if k != "EMPATHOS_UNIT_TESTS"}
    run = AppRun([FLUTTER, "test", "integration_test/voice_journal_test.dart", "-d", device,
                  f"--dart-define=API_URL=http://localhost:{backend}",
                  f"--dart-define=E2E_EMAIL={email}",
                  f"--dart-define=E2E_PASSWORD={password}"], env)
    awake = threading.Event()
    threading.Thread(target=keep_device_ready, args=(device, awake), daemon=True).start()
    try:
        assert run.wait("signed-in", 20 * 60).split()[0] == uid
        # The app is installed now: allow the microphone (no dialog) and hand it the recording.
        adb(device, "shell", "pm", "grant", PACKAGE, "android.permission.RECORD_AUDIO")
        adb(device, "shell", "mkdir", "-p", DEVICE_DIR)
        pushed = adb(device, "push", str(RECORDING), f"{DEVICE_DIR}/spoken_entry.wav", timeout=60)
        assert pushed.returncode == 0, pushed.stdout + pushed.stderr
        confirm("audio-ready")

        run.wait("listening", 3 * 60)
        first = int(run.wait("first-words", 4 * 60))
        caught_up = float(run.wait("caught-up", 4 * 60))
        print(f"  first words after {first / 1000:.1f} s (including connecting); "
              f"all words {caught_up:.1f} s after the recording ended")
        heard = run.wait("heard", 2 * 60)
        print("  heard:", heard)
        for words in ("mock exam", "four hours", "walk", "canal"):
            assert words in heard.lower(), f"'{words}' wasn't heard: {heard}"
        assert heard[0].isupper() and heard.rstrip().endswith("."), heard  # punctuation and capitals
        run.wait("saved", 2 * 60)

        # ---- the entry is text, marked as spoken, with what the client fixed
        snaps = until(lambda: [s for s in db().collection(f"users/{uid}/journals").stream()
                               if s.to_dict().get("source") == "voice"], "the spoken entry on the server")
        assert len(snaps) == 1
        jid, e = snaps[0].id, snaps[0].to_dict()
        assert e["clientId"] == jid and e["version"] == 1, e
        assert "with Hira" in e["text"] and "my friend" not in e["text"], e["text"]
        assert set(e) <= {"title", "text", "body", "source", "clientId", "createdAt", "editedAt", "version",
                          "analysisStatus", "topics", "analysisAttempts", "bookmarked", "photos"}, e  # no audio
        assert e["photos"] == [] and e["body"] is None, e

        # ---- Gemini finds its topics like any entry (ask again if it was busy, as the sweep would)
        def analysed():
            d = db().document(f"users/{uid}/journals/{jid}").get().to_dict()
            if d.get("analysisStatus") == "pending":
                topics.analyze(uid, jid)
                d = db().document(f"users/{uid}/journals/{jid}").get().to_dict()
            return d if d.get("analysisStatus") == "done" else None

        d = until(analysed, "topics from Gemini", 150, every=10)
        print("  topics:", d["topics"]["stressors"], d["topics"]["events"])
        assert d["topics"]["stressors"] + d["topics"]["events"]

        # ---- no audio was kept anywhere in the app's own storage
        files = adb(device, "shell", "run-as", PACKAGE, "find", ".", "-type", "f").stdout.split()
        assert files, "couldn't list the app's files"
        kept = [f for f in files if f.lower().endswith(AUDIO)]
        assert kept == [], f"audio left in the app's storage: {kept}"
        confirm("checked")
        assert run.proc.wait(5 * 60) == 0, run.tail()
    finally:
        adb(device, "shell", "rm", "-rf", DEVICE_DIR)
        awake.set()
        stop(run.proc)
