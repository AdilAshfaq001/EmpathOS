"""Live system tests: the whole backend against the real Firebase project and
LiveKit Cloud, with Firestore security rules checked through the REST API as
each person (exactly what the Android app and the portal can do).

Run from api/:   .venv\\Scripts\\python -m pytest tests/system -v

Every account is a throwaway (sys-*@example.com) and everything created is
deleted at the end, even when a test fails. Never run these with the unit
tests in one process: the unit tests swap in fakes.
"""
from __future__ import annotations

import os
import secrets
import time
from datetime import datetime, timedelta, timezone

import pytest

os.environ.setdefault("RUN_SCHEDULER", "false")
os.environ["RATE_LIMITS"] = "false"  # one machine creates all these accounts; test_03 runs a backend with them on

if os.environ.get("EMPATHOS_UNIT_TESTS"):
    pytest.skip("system tests can't share a process with the unit tests (fakes are active)",
                allow_module_level=True)

from app.config import get_settings  # noqa: E402

if not get_settings().credentials_path.exists():
    pytest.skip("no Firebase service account (api/serviceAccount.json)", allow_module_level=True)

import pyotp  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import video  # noqa: E402
from app import booking_rules as rules
from app.firebase import db, fb_auth  # noqa: E402
from app.main import app  # noqa: E402
from app.slots import TZ  # noqa: E402
from scripts.live import Rest, custom_signin, h, id_token, pw_signin  # noqa: E402

TAG = secrets.token_hex(3)


def png(n=1500):
    return b"\x89PNG\r\n\x1a\n" + secrets.token_bytes(n)


def pdf(n=2500):
    return b"%PDF-1.4\n" + secrets.token_bytes(n)


EVERY_DAY = {d: [{"start": "10:00", "end": "13:00"}]
             for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")}
HEC = {"degree": "MPhil Clinical Psychology", "university": "University of the Punjab", "year": 2017,
       "attestationType": "HEC e-attestation", "hecStampNumber": "HEC-AT-2017-55821"}


class Staff:
    """A therapist or admin who has passed 2FA."""

    def __init__(self, uid, email, pw, secret, tok, pre_tok):
        self.uid, self.email, self.pw = uid, email, pw
        self.secret = secret
        self.tok = tok  # carries mfa: true
        self.pre_tok = pre_tok  # signed in, 2FA not done
        self.rest = Rest(tok)
        self.enrolled_step = int(time.time() // 30)  # that TOTP code is spent (replay protection)

    @property
    def h(self):
        return h(self.tok)

    def fresh_code(self) -> str:
        """A TOTP code that hasn't been used yet, as the authenticator app shows it."""
        while int(time.time() // 30) <= self.enrolled_step:
            time.sleep(1)
        self.enrolled_step = int(time.time() // 30)
        return pyotp.TOTP(self.secret).now()


class Person:
    """An app user (client)."""

    def __init__(self, uid, name, tok):
        self.uid, self.name, self.tok = uid, name, tok
        self.rest = Rest(tok)

    @property
    def h(self):
        return h(self.tok)


class Live:
    """Builds accounts through the real flows and remembers what to delete."""

    def __init__(self):
        self.api = TestClient(app)
        self.users: list[str] = []
        self.paths: list[str] = []
        self._n = 0

    def _email(self, kind: str) -> str:
        """A throwaway address, unique across every test module in this run."""
        self._n += 1
        return f"sys-{kind}-{TAG}-{self._n}@example.com"

    # ------------------------------------------------------------------ accounts
    def _enroll_mfa(self, pre_tok: str) -> tuple[str, str]:
        r = self.api.post("/auth/mfa/setup", headers=h(pre_tok))
        assert r.status_code == 200, r.text
        secret = r.json()["secret"]
        r = self.api.post("/auth/mfa/enable", headers=h(pre_tok), json={"code": pyotp.TOTP(secret).now()})
        assert r.status_code == 200, r.text
        return secret, custom_signin(r.json()["customToken"])

    def admin(self) -> Staff:
        email, pw = self._email("admin"), "Sys-" + secrets.token_urlsafe(12)
        u = fb_auth().create_user(email=email, password=pw, display_name="Admin · System test", email_verified=True)
        fb_auth().set_custom_user_claims(u.uid, {"role": "admin"})
        self.users.append(u.uid)
        self.paths += [f"mfa/{u.uid}", f"keys/{u.uid}"]
        pre = pw_signin(email, pw)
        secret, tok = self._enroll_mfa(pre)
        return Staff(u.uid, email, pw, secret, tok, pre)

    def therapist(self, name: str, slug: str) -> Staff:
        """Registered, email verified and 2FA enrolled (status Draft)."""
        email, pw = self._email(slug), "Sys-" + secrets.token_urlsafe(12)
        r = self.api.post("/therapists/register", json={"fullName": name, "email": email, "password": pw,
                                                         "phone": "+92 300 1234567",
                                                         "profession": "clinical_psychologist"})
        assert r.status_code == 201, r.text
        uid = r.json()["uid"]
        self.users.append(uid)
        self.paths += [f"therapists/{uid}", f"mfa/{uid}", f"keys/{uid}"]
        fb_auth().update_user(uid, email_verified=True)  # the verification link was clicked
        pre = pw_signin(email, pw)
        secret, tok = self._enroll_mfa(pre)
        return Staff(uid, email, pw, secret, tok, pre)

    def verify(self, t: Staff, admin: Staff, publish: bool = True) -> None:
        """Credentials -> admin review -> Verified -> profile, hours, published."""
        for kind, data in (("cnic_front", png()), ("cnic_back", png()), ("selfie", png()),
                           ("attested_degree", pdf())):
            ext = "pdf" if kind == "attested_degree" else "png"
            r = self.api.post("/therapists/me/credentials/files", headers=t.h, data={"kind": kind},
                              files={"file": (f"{kind}.{ext}", data, "application/octet-stream")})
            assert r.status_code == 201, r.text
        cnic = f"35202-{secrets.randbelow(10**7):07d}-{secrets.randbelow(10)}"  # a suspension follows the CNIC
        r = self.api.post("/therapists/me/credentials", headers=t.h, json={"cnic": cnic, "hec": HEC})
        assert r.status_code == 201, r.text
        self.paths.append(f"evidence/{r.json()['caseId']}")
        assert self.api.get(f"/admin/cases/{t.uid}", headers=admin.h).status_code == 200
        r = self.api.post(f"/admin/cases/{t.uid}/evidence", headers=admin.h, files={"file": ("hec.png", png(), "image/png")})
        assert r.status_code == 201, r.text
        checks = {"nameMatches": True, "degreeMatches": True, "hecChecked": True, "selfieMatches": True}
        r = self.api.post(f"/admin/cases/{t.uid}/decision", headers=admin.h,
                          json={"decision": "Verified", "reason": "Matches HEC record", "checks": checks})
        assert r.status_code == 200, r.text
        r = self.api.put("/therapists/me/profile", headers=t.h, json={
            "title": "Clinical psychologist", "yearsExperience": 9,
            "about": "I help students and young adults with stress, anxiety and sleep.",
            "specialties": ["Anxiety", "Sleep"], "gender": "female", "languages": ["English", "Urdu"], "sessionFee": 3000})
        assert r.status_code == 200, r.text
        r = self.api.put("/therapists/me/schedule", headers=t.h,
                         json={"sessionMinutes": 50, "bufferMinutes": 10, "weekly": EVERY_DAY})
        assert r.status_code == 200, r.text
        assert self.api.post("/therapists/me/booking-rules", headers=t.h).status_code == 200
        if publish:
            r = self.api.post("/therapists/me/publish", headers=t.h, json={"published": True})
            assert r.status_code == 200, r.text

    def client(self, name: str) -> Person:
        u = fb_auth().create_user(email=self._email(f"user-{name.lower()}"), display_name=name)
        self.users.append(u.uid)
        self.paths.append(f"users/{u.uid}")
        r = self.api.post("/users/me/init", headers=h(id_token(u.uid)), json={"displayName": name})
        assert r.status_code == 200, r.text
        db().document(f"users/{u.uid}/consents/bookingRules").set({"noticeVersion": rules.VERSION})
        return Person(u.uid, name, id_token(u.uid))  # a fresh token carries role=user

    def accept_and_pay(self, aid: str, t: Staff, c: Person) -> dict:
        """The therapist accepts and the client pays: the session is booked."""
        r = self.api.post(f"/appointments/{aid}/accept", headers=t.h)
        assert r.status_code == 200 and r.json()["status"] == "Accepted", r.text
        return self.pay(aid, c)

    def pay(self, aid: str, c: Person) -> dict:
        r = self.api.post(f"/appointments/{aid}/pay", headers=c.h, json={"amount": self.appt(aid)["fee"]})
        assert r.status_code == 200 and r.json()["status"] == "Confirmed", r.text
        return self.appt(aid)

    # ------------------------------------------------------------------ data
    def slot(self, t: Staff, start: datetime, minutes: int = 50) -> str:
        """A bookable time, as the schedule generator would write it."""
        sid = start.astimezone(TZ).strftime("%Y%m%d-%H%M")
        db().document(f"therapists/{t.uid}/availability/{sid}").set(
            {"start": start, "end": start + timedelta(minutes=minutes), "booked": False})
        return sid

    def seed_appointment(self, t: Staff, c: Person, **over) -> str:
        """An appointment placed directly (for clock-driven and webhook checks)."""
        start = over.pop("start", datetime.now(timezone.utc) - timedelta(minutes=5))
        ref = db().collection("appointments").document()
        ref.set({"userId": c.uid, "userDisplayName": c.name, "therapistId": t.uid, "therapistName": "Dr. Sys Test",
                 "slotId": f"sys-{ref.id}", "start": start, "end": start + timedelta(minutes=50), "fee": 3000,
                 "status": "Ready", "note": "", "roomName": None, "userJoinedAt": None, "therapistJoinedAt": None,
                 **over})
        return ref.id

    def appt(self, aid: str) -> dict:
        return db().document(f"appointments/{aid}").get().to_dict()

    def notes_for(self, uid: str) -> list[dict]:
        return [s.to_dict() for s in db().collection("notifications").where("recipientId", "==", uid).stream()]

    # ------------------------------------------------------------------ cleanup
    def cleanup(self):
        d = db()
        for uid in self.users:
            for col, field in (("appointments", "therapistId"), ("appointments", "userId"),
                               ("notebooks", "therapistId"), ("shares", "therapistId"), ("shares", "userId"),
                               ("notifications", "recipientId"), ("payments", "therapistId"), ("auditLog", "targetId"), ("auditLog", "actorId")):
                for s in d.collection(col).where(field, "==", uid).stream():
                    if col == "appointments" and s.to_dict().get("roomName") and video.configured():
                        try:
                            video.close_room(s.id)
                        except Exception:
                            pass
                    d.recursive_delete(s.reference)
            for s in d.collection("identities").where("therapistIds", "array_contains", uid).stream():
                s.reference.delete()
        for p in self.paths:
            d.recursive_delete(d.document(p))
        for uid in self.users:
            try:
                fb_auth().delete_user(uid)
            except Exception:
                pass


@pytest.fixture(scope="session")
def live():
    w = Live()
    try:
        yield w
    finally:
        w.cleanup()


