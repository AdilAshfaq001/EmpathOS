"""One test for each attack, written the way an attacker would try it.

    .venv\\Scripts\\python -m pytest tests/unit/test_security.py -v

The portal's side (XSS on the page, clickjacking) is in therapist-portal/src/security.test.jsx,
and the database rules are checked against the real project in tests/system.
"""
import base64
import json
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from pathlib import Path

import jwt
import pyotp
import pytest

from app import protect
from app.config import get_settings
from tests.fakes import FakeDocumentRef
from tests.unit.test_onboarding import enroll, pdf, png, register


def soon(w, **d):
    return w.now().replace(second=0, microsecond=0) + timedelta(**(d or {"days": 3}))


@pytest.fixture
def slow_db(monkeypatch):
    """Reads take a moment, as real ones do, so requests sent together really overlap."""
    real = FakeDocumentRef.get

    def get(self, *a, **k):
        snap = real(self, *a, **k)
        time.sleep(0.005)
        return snap
    monkeypatch.setattr(FakeDocumentRef, "get", get)


# ---------------------------------------------------------------- injection
@pytest.mark.parametrize("evil", ["' OR '1'='1", "x'; DROP TABLE users;--", '{"$ne": null}', "../../etc/passwd"])
def test_sql_and_nosql_injection_in_ids(world, evil):
    tid, _ = world.therapist()
    _, utok = world.client()
    sid = world.slot(tid, soon(world))
    assert world.post(utok, "/appointments", therapistId=evil, slotId=sid).status_code == 422
    assert world.post(utok, "/appointments", therapistId=tid, slotId=evil).status_code == 422
    assert world.post(utok, "/appointments", therapistId={"$ne": None}, slotId=sid).status_code == 422
    assert not world.db.dump("appointments/")


def test_nosql_path_injection_cannot_reach_another_document(world):
    """A '/' in an id would otherwise point Firestore at a different, deeper document."""
    tid, _ = world.therapist()
    _, utok = world.client()
    sid = world.slot(tid, soon(world))
    for bad in (f"{tid}/availability/{sid}", f"../therapists/{tid}", "a/b/c"):
        assert world.post(utok, "/appointments", therapistId=bad, slotId=sid).status_code == 422
    for bad in ("..%2Fx", "a.b", "x%00", "'%20OR%201=1", "%24ne"):
        assert world.api.get(f"/appointments/{bad}/options", headers=world.h(utok)).status_code == 404


def test_injection_text_is_stored_as_plain_text(world):
    tid, _ = world.therapist()
    _, utok = world.client()
    note = "'; DROP TABLE users;-- {\"$gt\": \"\"}"
    aid, _ = world.request(tid, utok, soon(world), note=note)
    assert world.appt(aid)["note"] == note  # only words: nothing ran, nothing changed


def test_stored_xss_is_returned_as_data_never_as_a_page(world):
    tid, ttok = world.therapist()
    _, utok = world.client()
    _, nid = world.book(tid, ttok, utok, soon(world))
    evil = "<script>alert(document.cookie)</script>"
    pid = world.ok(ttok, f"/notebooks/{nid}/pages", title="Plan", content=evil)["id"]
    r = world.api.get(f"/notebooks/{nid}/pages/{pid}", headers=world.h(ttok))
    assert r.headers["content-type"] == "application/json"
    assert r.headers["x-content-type-options"] == "nosniff"
    assert "default-src 'none'" in r.headers["content-security-policy"]


# ---------------------------------------------------------------- other websites (CSRF, CORS, clickjacking)
def test_csrf_a_browser_cannot_be_tricked_into_acting(world):
    tid, _ = world.therapist()
    _, utok = world.client()
    sid = world.slot(tid, soon(world))
    # What another site can make a browser send: its cookies. We don't use any.
    r = world.api.post("/appointments", json={"therapistId": tid, "slotId": sid},
                       headers={"Origin": "https://evil.example", "Cookie": f"session={utok}; token={utok}"})
    assert r.status_code == 401 and "set-cookie" not in r.headers


def test_cors_only_allows_the_portal(world):
    ask = {"Access-Control-Request-Method": "POST", "Access-Control-Request-Headers": "authorization"}
    r = world.api.options("/appointments", headers={"Origin": "https://evil.example", **ask})
    assert "access-control-allow-origin" not in r.headers
    mine = get_settings().cors_origin_list[0]
    assert world.api.options("/appointments", headers={"Origin": mine, **ask}).headers["access-control-allow-origin"] == mine


def test_clickjacking_headers(world):
    h = world.api.get("/health").headers
    assert h["x-frame-options"] == "DENY" and "frame-ancestors 'none'" in h["content-security-policy"]


# ---------------------------------------------------------------- fake sign-ins
def test_forged_tokens_are_refused(world):
    uid, _ = world.admin()
    claims = {"uid": uid, "sub": uid, "role": "admin", "mfa": True, "email_verified": True}
    b64 = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
    unsigned = f"{b64({'alg': 'none', 'typ': 'JWT'})}.{b64(claims)}."
    own_key = jwt.encode(claims, "the attacker's own key, long enough for HS256", algorithm="HS256")
    for tok in (unsigned, own_key, "garbage", ""):
        assert world.api.get("/admin/cases", headers=world.h(tok)).status_code == 401
    assert world.api.get("/admin/cases").status_code == 401


def test_session_token_stops_working_after_sign_out_everywhere(world):
    _, tok = world.therapist()
    world.ok(tok, "/auth/mfa/signout-everywhere")
    assert world.api.get("/clients", headers=world.h(tok)).status_code == 401


# ---------------------------------------------------------------- guessing (brute force)
def test_brute_force_of_2fa_is_locked_after_five(world):
    tok, secret, *_ = enroll(world, register(world))
    tries = [world.post(tok, "/auth/mfa/verify", code="000000").status_code for _ in range(8)]
    assert tries == [400, 400, 400, 400, 429, 429, 429, 429]
    right = pyotp.TOTP(secret).at(time.time() + 30)
    assert world.post(tok, "/auth/mfa/verify", code=right).status_code == 429


def test_brute_force_at_the_same_moment_is_locked_too(world, slow_db, monkeypatch):
    """The gap this closes: guesses sent together used to read the same count of wrong tries."""
    monkeypatch.setattr(get_settings(), "rate_limits", False)  # the lock alone must hold
    uid = register(world)
    tok, *_ = enroll(world, uid)
    with ThreadPoolExecutor(16) as pool:
        got = list(pool.map(lambda _: world.post(tok, "/auth/mfa/verify", code="000000").status_code, range(40)))
    assert got.count(400) == 4 and got.count(429) == 36
    assert world.db.raw(f"mfa/{uid}")["lockedUntil"]


def test_replay_one_backup_code_used_many_times_at_once(world, slow_db, monkeypatch):
    monkeypatch.setattr(get_settings(), "mfa_max_failures", 1000)
    monkeypatch.setattr(get_settings(), "rate_limits", False)
    tok, _, backup, *_ = enroll(world, register(world))
    with ThreadPoolExecutor(16) as pool:
        got = list(pool.map(lambda _: world.post(tok, "/auth/mfa/verify", code=backup[0]).status_code, range(20)))
    assert got.count(200) == 1


# ---------------------------------------------------------------- flooding (DoS)
def test_flooding_is_slowed_down_then_allowed_again(world, monkeypatch):
    monkeypatch.setattr(get_settings(), "requests_per_minute", 5)
    at = [1000.0]
    monkeypatch.setattr(protect, "_clock", lambda: at[0])
    got = [world.api.get("/health") for _ in range(7)]
    assert [r.status_code for r in got] == [200] * 5 + [429] * 2
    assert 1 <= int(got[-1].headers["retry-after"]) <= 61
    at[0] += 61
    assert world.api.get("/health").status_code == 200


def test_mass_fake_sign_ups_are_limited(world):
    for i in range(10):
        register(world, email=f"fake{i}@example.com")
    r = world.api.post("/therapists/register", json={"fullName": "Fake", "email": "fake11@example.com"})
    assert r.status_code == 429


def test_oversized_requests_are_refused(world):
    _, tok = world.client()
    most = get_settings().max_request_bytes
    h = {**world.h(tok), "Content-Type": "application/json"}
    assert world.api.post("/journals/prompts", headers=h, content=b"x" * (most + 1)).status_code == 413

    def chunks():  # doesn't say its size
        for _ in range(most // 1_000_000 + 2):
            yield b"x" * 1_000_000
    assert world.api.post("/journals/prompts", headers=h, content=chunks()).status_code == 413


# ---------------------------------------------------------------- other people's data, higher roles
def test_idor_another_clients_appointment(world):
    tid, ttok = world.therapist()
    _, sara = world.client("Sara")
    _, eve = world.client("Eve")
    aid, nid = world.book(tid, ttok, sara, soon(world))
    _, other = world.therapist("Dr. Other")
    for tok in (eve, other):
        assert world.api.get(f"/appointments/{aid}/options", headers=world.h(tok)).status_code == 404
        assert world.post(tok, f"/appointments/{aid}/cancel").status_code == 404
        assert world.post(tok, f"/appointments/{aid}/join").status_code == 404
    assert world.api.get(f"/notebooks/{nid}", headers=world.h(other)).status_code == 404
    assert world.appt(aid)["status"] == "Confirmed"


def test_privilege_escalation(world):
    uid, utok = world.client()
    tid, ttok = world.therapist()
    _, half = world.therapist("Dr. No Code", mfa=False)
    for tok in (utok, ttok, half):
        assert world.api.get("/admin/cases", headers=world.h(tok)).status_code == 403
        assert world.post(tok, f"/admin/therapists/{tid}/suspend", reason="because").status_code == 403
    assert world.api.get("/clients", headers=world.h(half)).status_code == 403  # password alone isn't enough
    # Asking for a role, or writing one in your own document, changes nothing
    world.ok(utok, "/users/me/init", displayName="Eve", role="admin")
    world.db.document(f"users/{uid}").update({"role": "admin"})
    assert world.auth.get_user(uid).custom_claims == {"role": "user"}
    assert world.api.get("/admin/cases", headers=world.h(utok)).status_code == 403


def test_mass_assignment_extra_fields_are_ignored(world):
    tid, _ = world.therapist(fee=3000)
    _, utok = world.client()
    aid, _ = world.request(tid, utok, soon(world), fee=1, status="Confirmed", paidAt="2026-01-01")
    a = world.appt(aid)
    assert a["fee"] == 3000 and a["status"] == "Pending" and not a.get("paidAt")


def test_price_tampering(world):
    tid, ttok = world.therapist(fee=3000)
    _, utok = world.client()
    aid, _ = world.request(tid, utok, soon(world))
    world.ok(ttok, f"/appointments/{aid}/accept")
    for amount in (1, 0, -3000, 2999):
        assert world.post(utok, f"/appointments/{aid}/pay", amount=amount).status_code in (409, 422)
    assert world.appt(aid)["status"] == "Accepted"


def test_race_condition_two_clients_one_slot(world, slow_db):
    tid, _ = world.therapist()
    toks = [world.client(f"Client {i}")[1] for i in range(6)]
    sid = world.slot(tid, soon(world))
    with ThreadPoolExecutor(6) as pool:
        got = list(pool.map(lambda t: world.post(t, "/appointments", therapistId=tid, slotId=sid).status_code, toks))
    assert sorted(got) == [201] + [409] * 5


# ---------------------------------------------------------------- files
def test_harmful_uploads(world):
    _, _, _, tok, _ = enroll(world, register(world))
    send = lambda name, data, mime: world.api.post(
        "/therapists/me/credentials/files", headers=world.h(tok), data={"kind": "cnic_front"}, files={"file": (name, data, mime)})
    for name, data in [("cnic.png", b"MZ\x90\x00 a program"), ("cnic.pdf", b"<?php system($_GET['c']); ?>"),
                       ("cnic.jpg", b"<html><script>alert(1)</script>"), ("cnic.svg", b"<svg onload=alert(1)>")]:
        assert send(name, data, "image/png").status_code == 400  # the name and the claimed type don't count
    assert send("big.png", png(3 * 1024 * 1024 + 1), "image/png").status_code == 400
    r = send("../../../windows/system32/evil.pdf", pdf(), "application/pdf")  # path traversal: the name is only a label
    assert r.status_code == 201 and len(r.json()["id"]) == 32


def test_a_stolen_database_has_no_readable_notes_or_documents(world):
    tid, ttok = world.therapist()
    _, utok = world.client()
    _, nid = world.book(tid, ttok, utok, soon(world))
    world.ok(ttok, f"/notebooks/{nid}/pages", title="Plan", content="<p>very private words</p>")
    assert "very private words" not in repr(world.db.dump("notebooks/"))


# ---------------------------------------------------------------- leaks
def test_the_list_of_endpoints_is_not_public(world):
    for path in ("/docs", "/redoc", "/openapi.json"):
        assert world.api.get(path).status_code == 404


def test_errors_do_not_show_internals(world):
    _, tok = world.client()
    r = world.api.post("/appointments", headers={**world.h(tok), "Content-Type": "application/json"}, content=b"{broken")
    assert r.status_code == 422 and "Traceback" not in r.text and ".py" not in r.text


def test_fake_video_webhook(world):
    r = world.api.post("/webhooks/livekit", content=b'{"event":"room_finished"}', headers={"Authorization": "forged"})
    assert r.status_code == 401


def test_no_secrets_in_the_code():
    """Keys belong in api/.env, which git ignores."""
    root = Path(__file__).resolve().parents[3]
    files = [p for d in ("api/app", "therapist-portal/src", "user-app/lib") for p in (root / d).rglob("*")
             if p.suffix in (".py", ".js", ".jsx", ".dart")]
    assert len(files) > 100
    for p in files:
        text = p.read_text(encoding="utf-8")
        assert "BEGIN PRIVATE KEY" not in text and "BEGIN RSA PRIVATE KEY" not in text, p
    ignored = (root / ".gitignore").read_text(encoding="utf-8").split()
    assert ".env" in ignored and "serviceAccount*.json" in ignored
