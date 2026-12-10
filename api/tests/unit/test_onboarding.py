"""M1 therapist onboarding: register, email check, TOTP 2FA with backup codes,
encrypted chunked credential files, credential submission (sections 3.1, 3.14)."""
import secrets
import time

import pyotp
import pytest

from app.routers.therapists import mask_cnic

HEC = {"degree": "MPhil Clinical Psychology", "university": "University of the Punjab", "year": 2017,
       "attestationType": "HEC e-attestation", "hecStampNumber": "HEC-AT-2017-55821"}


def png(n=2000):
    return b"\x89PNG\r\n\x1a\n" + secrets.token_bytes(n)


def pdf(n=3000):
    return b"%PDF-1.4\n" + secrets.token_bytes(n)


def register(w, email="dr.test@example.com", profession="clinical_psychologist"):
    r = w.api.post("/therapists/register", json={"fullName": "Dr. Unit Test", "email": email,
                                                 "password": "Correct-horse-9", "phone": "+92 300 1234567",
                                                 "profession": profession})
    assert r.status_code == 201, r.text
    return r.json()["uid"]


def enroll(w, uid):
    """Email verified -> setup -> enable -> session with the mfa claim."""
    w.auth.update_user(uid, email_verified=True)
    tok = w.auth.sign_in(uid)
    secret = w.api.post("/auth/mfa/setup", headers=w.h(tok)).json()["secret"]
    code = pyotp.TOTP(secret).now()
    body = w.api.post("/auth/mfa/enable", headers=w.h(tok), json={"code": code}).json()
    return tok, secret, body["backupCodes"], w.auth.sign_in_with_custom_token(body["customToken"]), code


def test_register_creates_draft_therapist_without_contact_details(world):
    uid = register(world)
    assert world.auth.get_user(uid).custom_claims == {"role": "therapist"}
    t = world.db.raw(f"therapists/{uid}")
    assert t["verificationStatus"] == "Draft" and t["published"] is False
    assert "example.com" not in repr(t) and "1234567" not in repr(t)
    assert world.db.raw(f"therapists/{uid}/private/account") == {"email": "dr.test@example.com", "phone": "+92 300 1234567"}
    r = world.api.post("/therapists/register", json={"fullName": "Dup", "email": "dr.test@example.com",
                                                     "password": "Correct-horse-9", "phone": "+92 300 1234567",
                                                     "profession": "psychiatrist"})
    assert r.status_code == 409


@pytest.mark.parametrize("field,value", [("password", "short"), ("phone", "call me"), ("profession", "counsellor"),
                                         ("email", "not-an-email")])
def test_register_validation(world, field, value):
    body = {"fullName": "Dr. X", "email": "x@example.com", "password": "Correct-horse-9", "phone": "+92 300 1234567",
            "profession": "psychiatrist", field: value}
    assert world.api.post("/therapists/register", json=body).status_code == 422


def test_2fa_needs_verified_email_then_enrols(world):
    uid = register(world)
    tok = world.auth.sign_in(uid)
    assert world.api.post("/auth/mfa/setup", headers=world.h(tok)).status_code == 403
    tok, secret, backup, mtok, used = enroll(world, uid)
    assert len(backup) == 10
    claims = world.auth.verify_id_token(mtok)
    assert claims["mfa"] is True and claims["role"] == "therapist"
    raw = world.db.raw(f"mfa/{uid}")
    assert secret.encode() not in raw["secretEnc"] and all(b not in repr(raw["backupCodes"]) for b in backup)
    status = world.api.get("/auth/mfa/status", headers=world.h(tok)).json()
    assert status == {"enrolled": True, "backupCodesLeft": 10, "sessionVerified": False}
    assert world.api.post("/auth/mfa/setup", headers=world.h(tok)).status_code == 409


def test_stale_token_email_check_falls_back_to_account(world):
    uid = register(world)
    tok = world.auth.sign_in(uid)  # minted before the link was clicked
    world.auth.update_user(uid, email_verified=True)
    assert world.api.get("/auth/mfa/status", headers=world.h(tok)).status_code == 200


def test_totp_replay_backup_codes_and_lockout(world):
    uid = register(world)
    tok, secret, backup, mtok, used = enroll(world, uid)
    verify = lambda code: world.api.post("/auth/mfa/verify", headers=world.h(tok), json={"code": code})
    assert verify(used).status_code == 400  # replayed code
    assert verify(pyotp.TOTP(secret).at(time.time() + 30)).status_code == 200
    r = verify(backup[0].upper())
    assert r.status_code == 200 and r.json()["usedBackupCode"] and r.json()["backupCodesLeft"] == 9
    r = verify(backup[0])  # single use, and it says so
    assert r.status_code == 400 and "already been used" in r.json()["detail"]
    r = verify("zzzz-zzzz")
    assert r.status_code == 400 and r.json()["detail"].startswith("That backup code didn't work")
    assert "3 tries left" in r.json()["detail"]
    r = verify("000000")
    assert r.status_code == 400 and r.json()["detail"].startswith("That code didn't work. Check your authenticator")
    assert "2 tries left" in r.json()["detail"]
    verify("000000")
    r = verify("000000")  # the 5th wrong code pauses it straight away
    assert r.status_code == 429 and "paused for 5 minutes" in r.json()["detail"]
    assert verify(pyotp.TOTP(secret).now()).status_code == 429  # even a right code waits


def test_staff_routes_need_the_mfa_claim(world):
    uid = register(world)
    world.auth.update_user(uid, email_verified=True)
    tok = world.auth.sign_in(uid)
    assert world.api.get("/therapists/me/application", headers=world.h(tok)).status_code == 403
    _, _, _, mtok, _ = enroll(world, uid)
    assert world.api.get("/therapists/me/application", headers=world.h(mtok)).status_code == 200


def test_signout_everywhere_revokes_sessions(world):
    uid = register(world)
    _, _, _, mtok, _ = enroll(world, uid)
    assert world.api.post("/auth/mfa/signout-everywhere", headers=world.h(mtok)).status_code == 200
    r = world.api.get("/therapists/me/application", headers=world.h(mtok))
    assert r.status_code == 401 and "ended" in r.json()["detail"]


def test_backup_codes_can_be_regenerated_with_a_fresh_code(world):
    uid = register(world)
    tok, secret, backup, mtok, used = enroll(world, uid)
    r = world.api.post("/auth/mfa/backup-codes", headers=world.h(mtok),
                       json={"code": pyotp.TOTP(secret).at(time.time() + 30)})
    assert r.status_code == 200 and len(r.json()["backupCodes"]) == 10
    r = world.api.post("/auth/mfa/verify", headers=world.h(tok), json={"code": backup[1]})
    assert r.status_code == 400 and "didn't work" in r.json()["detail"]  # old codes are gone, not "used"


def test_credential_files_and_submission(world):
    uid = register(world)
    _, _, _, mtok, _ = enroll(world, uid)
    app_ = world.api.get("/therapists/me/application", headers=world.h(mtok)).json()
    assert set(app_["requiredFiles"]) == {"attested_degree", "cnic_back", "cnic_front", "selfie"}
    up = lambda kind, data, name="f.png": world.api.post("/therapists/me/credentials/files", headers=world.h(mtok),
                                                         data={"kind": kind}, files={"file": (name, data, "image/png")})
    assert up("selfie", b"MZ\x90\x00not an image").status_code == 400  # disguised executable
    assert up("selfie", png(3 * 1024 * 1024 + 10)).status_code == 400  # over 3 MB
    assert up("passport", png()).status_code == 400
    degree = pdf(1_200_000)
    ids = {k: up(k, d).json()["id"] for k, d in
           {"cnic_front": png(), "cnic_back": png(), "selfie": png(), "attested_degree": degree}.items()}
    new_selfie = up("selfie", png()).json()["id"]
    assert world.db.raw(f"therapists/{uid}/files/{ids['selfie']}") is None  # draft replacement deletes the old one
    chunks = world.db.dump(f"therapists/{uid}/files/{ids['attested_degree']}/chunks/")
    joined = b"".join(c["data"] for c in chunks.values())
    assert len(chunks) == 2 and degree[:200] not in joined
    assert world.api.post("/therapists/me/credentials", headers=world.h(mtok),
                          json={"cnic": "35202-1234567-1"}).status_code == 400
    assert world.api.post("/therapists/me/credentials", headers=world.h(mtok),
                          json={"cnic": "3520212345671", "hec": HEC}).status_code == 422
    r = world.api.post("/therapists/me/credentials", headers=world.h(mtok), json={"cnic": "35202-1234567-1", "hec": HEC})
    assert r.status_code == 201
    cred = world.db.raw(f"therapists/{uid}/credentials/{r.json()['caseId']}")
    assert cred["cnicMasked"] == "35202-***-1" and b"1234567" not in cred["cnicEncrypted"]
    assert world.db.raw(f"therapists/{uid}")["verificationStatus"] == "Submitted"
    assert up("selfie", png()).status_code == 409  # locked while under review
    assert new_selfie


def test_mask_cnic():
    assert mask_cnic("35202-1234567-1") == "35202-***-1"
