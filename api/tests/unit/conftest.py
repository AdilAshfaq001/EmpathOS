"""Unit-test setup: every test runs against in-memory Firestore, Auth and
LiveKit fakes, with throwaway keys. Nothing here touches the real project."""
import base64
import os
import secrets
from datetime import datetime, timedelta, timezone

# Settings are read from the environment before api/.env, so these win.
os.environ["EMPATHOS_UNIT_TESTS"] = "1"
os.environ["MASTER_KEY"] = base64.b64encode(secrets.token_bytes(32)).decode()
os.environ["LIVEKIT_URL"] = "wss://unit-test.livekit.invalid"
os.environ["LIVEKIT_API_KEY"] = "APIunittest"
os.environ["LIVEKIT_API_SECRET"] = "unit-test-secret-" + "x" * 32
os.environ["RUN_SCHEDULER"] = "false"
os.environ["GEMINI_API_KEY"] = ""  # unit tests never call Gemini; tests that need topics use a fake
os.environ["DEEPGRAM_API_KEY"] = "dg-unit-test-key"  # never sent anywhere: voice tests use a fake Deepgram

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import firebase, keys, topics, video  # noqa: E402
from app.routers import voice  # noqa: E402
from app.config import get_settings  # noqa: E402
from app.main import app  # noqa: E402
from app.slots import TZ  # noqa: E402
from tests.fakes import FakeAuth, FakeFirestore  # noqa: E402

get_settings.cache_clear()


class FakeVideo:
    """LiveKit room service stand-in: rooms and who is connected."""

    def __init__(self):
        self.rooms: dict[str, set[str]] = {}
        self.deleted: list[str] = []
        self.removed: list[tuple[str, str]] = []
        self.fail = False

    def _check(self):
        if self.fail:
            raise video.VideoUnavailable("Can't reach the video service right now. Please try again.")

    def create_room(self, name):
        self._check()
        self.rooms.setdefault(name, set())

    def delete_room(self, name):
        self._check()
        self.deleted.append(name)
        return self.rooms.pop(name, None) is not None

    def remove_participant(self, name, ident):
        self._check()
        self.removed.append((name, ident))
        self.rooms.get(name, set()).discard(ident)

    def participants(self, name):
        self._check()
        return None if name not in self.rooms else sorted(self.rooms[name])

    # test helpers
    def connect(self, aid, identity):
        self.rooms.setdefault(video.room_name(aid), set()).add(identity)

    def disconnect(self, aid, identity):
        self.rooms.get(video.room_name(aid), set()).discard(identity)


class World:
    """Builds accounts and data the way the real flows would, for route tests."""

    def __init__(self, db: FakeFirestore, auth: FakeAuth, lk: FakeVideo):
        self.db, self.auth, self.lk = db, auth, lk
        self.api = TestClient(app)

    @staticmethod
    def h(tok):
        return {"Authorization": f"Bearer {tok}"}

    def now(self):
        return datetime.now(timezone.utc)

    def therapist(self, name="Dr. Ayesha Khan", status="Verified", published=True,
                  profession="clinical_psychologist", mfa=True, email_verified=True):
        u = self.auth.create_user(email=f"t-{secrets.token_hex(4)}@example.com", display_name=name,
                                  email_verified=email_verified)
        self.auth.set_custom_user_claims(u.uid, {"role": "therapist"})
        self.db.document(f"therapists/{u.uid}").set({
            "profile": {"fullName": name, "title": "Clinical psychologist", "about": "x" * 60,
                        "specialties": ["Anxiety"], "languages": ["English"]},
            "profession": profession, "verificationStatus": status, "published": published,
            "createdAt": self.now(),
        })
        return u.uid, self.auth.sign_in(u.uid, **({"mfa": True} if mfa else {}))

    def admin(self, name="Admin"):
        u = self.auth.create_user(email=f"a-{secrets.token_hex(4)}@example.com", display_name=name, email_verified=True)
        self.auth.set_custom_user_claims(u.uid, {"role": "admin"})
        return u.uid, self.auth.sign_in(u.uid, mfa=True)

    def client(self, name="Sara M."):
        u = self.auth.create_user(email=f"u-{secrets.token_hex(4)}@example.com", display_name=name)
        self.auth.set_custom_user_claims(u.uid, {"role": "user"})
        self.db.document(f"users/{u.uid}").set({"displayName": name, "role": "user", "createdAt": self.now()})
        return u.uid, self.auth.sign_in(u.uid)

    def slot(self, tid, start: datetime, minutes=50, mode="online", booked=False, appointment_id=None):
        sid = start.astimezone(TZ).strftime("%Y%m%d-%H%M")
        data = {"start": start, "end": start + timedelta(minutes=minutes), "mode": mode, "booked": booked}
        if appointment_id:
            data["appointmentId"] = appointment_id
        self.db.document(f"therapists/{tid}/availability/{sid}").set(data)
        return sid

    def appointment(self, tid, uid, start: datetime, status="Confirmed", mode="online", minutes=50,
                    client_name="Sara M.", therapist_name="Dr. Ayesha Khan", **extra):
        ref = self.db.collection("appointments").document()
        ref.set({"userId": uid, "userDisplayName": client_name, "therapistId": tid, "therapistName": therapist_name,
                 "slotId": f"seed-{ref.id}", "start": start, "end": start + timedelta(minutes=minutes),
                 "mode": mode, "status": status, "note": "", "roomName": None, "userJoinedAt": None,
                 "therapistJoinedAt": None, "endedAt": None, "endedBy": None, "rating": None, **extra})
        return ref.id

    def appt(self, aid):
        return self.db.raw(f"appointments/{aid}")

    def book_and_accept(self, tid, ttok, utok, start, mode="online"):
        sid = self.slot(tid, start, mode=mode)
        r = self.api.post("/appointments", headers=self.h(utok), json={"therapistId": tid, "slotId": sid, "mode": mode})
        assert r.status_code == 201, r.text
        aid = r.json()["appointmentId"]
        r = self.api.post(f"/appointments/{aid}/accept", headers=self.h(ttok))
        assert r.status_code == 200, r.text
        return aid, r.json()["notebookId"]

    def notifications(self, uid, type_=None):
        return [d for p, d in self.db.dump("notifications/").items()
                if d["recipientId"] == uid and (type_ is None or d["type"] == type_)]


@pytest.fixture(autouse=True)
def world():
    fdb, fauth, fvideo = FakeFirestore(), FakeAuth(), FakeVideo()
    firebase.use_test_backends(fdb, fauth)
    video.set_backend(fvideo)
    keys.clear_cache()
    get_settings.cache_clear()
    yield World(fdb, fauth, fvideo)
    firebase.use_test_backends(None, None)
    video.set_backend(None)
    topics.set_backend(None)
    voice.set_backend(None)
    keys.clear_cache()
