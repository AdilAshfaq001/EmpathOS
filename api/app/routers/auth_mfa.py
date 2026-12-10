"""Two-step sign-in with an authenticator app and backup codes (design doc v2,
sections 3.1, 3.14, 7.3: no SMS, free plan, pyotp on the backend).

Flow: password sign-in on the client -> email verified -> POST /auth/mfa/verify
with a 6-digit code -> backend returns a Firebase custom token whose session
carries `mfa: true` -> client calls signInWithCustomToken. Firestore rules and
this API both require that claim for therapists and admins.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from .. import crypto, mfa
from ..config import get_settings
from ..firebase import SERVER_TIMESTAMP, db, fb_auth
from ..keys import get_data_key
from ..security import Principal, staff, staff_pre_mfa

router = APIRouter(prefix="/auth/mfa", tags=["auth"])


class CodeIn(BaseModel):
    code: str = Field(min_length=6, max_length=20)


def _ref(uid: str):
    return db().collection("mfa").document(uid)


def _ctx(uid: str) -> str:
    return f"mfa:{uid}"


def _custom_token(uid: str) -> str:
    token = fb_auth().create_custom_token(uid, {"mfa": True})
    return token.decode() if isinstance(token, bytes) else token


def _locked(mins: int) -> HTTPException:
    return HTTPException(
        429, f"Too many wrong codes. Two-step sign-in is paused for {mins} minute{'s' if mins > 1 else ''}. Try again then."
    )


def _check_lock(data: dict) -> None:
    until = data.get("lockedUntil")
    if until and until > datetime.now(timezone.utc):
        raise _locked(max(1, int((until - datetime.now(timezone.utc)).total_seconds() // 60) + 1))


# What went wrong, in the words the person needs (authenticator code, backup code, used backup code).
FAIL_TEXT = {
    "totp": "That code didn't work. Check your authenticator app and try again.",
    "backup": "That backup code didn't work. Check it against the codes you saved and try again.",
    "backup_used": "That backup code has already been used. Each code works once, so try another one.",
}


def _fail(uid: str, data: dict, kind: str = "totp") -> HTTPException:
    """Count a wrong code. The last allowed one pauses two-step sign-in straight away."""
    s = get_settings()
    failures = int(data.get("failures", 0)) + 1
    if failures >= s.mfa_max_failures:
        _ref(uid).set({"failures": 0, "lockedUntil": datetime.now(timezone.utc) + timedelta(minutes=s.mfa_lock_minutes)}, merge=True)
        return _locked(s.mfa_lock_minutes)
    _ref(uid).set({"failures": failures}, merge=True)
    left = s.mfa_max_failures - failures
    text = FAIL_TEXT[kind]
    if left <= 3:
        text += f" {left} {'try' if left == 1 else 'tries'} left before it's paused for {s.mfa_lock_minutes} minutes."
    return HTTPException(400, text)


@router.get("/status")
def status(p: Principal = Depends(staff_pre_mfa)):
    snap = _ref(p.uid).get()
    data = snap.to_dict() if snap.exists else {}
    return {
        "enrolled": bool(data.get("enrolled")),
        "backupCodesLeft": len(data.get("backupCodes", [])),
        "sessionVerified": p.mfa,
    }


@router.post("/setup")
def setup(p: Principal = Depends(staff_pre_mfa)):
    """Start enrolment: returns the otpauth URI to show as a QR code."""
    snap = _ref(p.uid).get()
    if snap.exists and snap.get("enrolled"):
        raise HTTPException(409, "Two-step sign-in is already on for this account.")
    secret = mfa.new_secret()
    key = get_data_key(p.uid)
    _ref(p.uid).set(
        {"pendingSecretEnc": crypto.encrypt_text(key, secret, _ctx(p.uid)), "enrolled": False, "failures": 0},
        merge=True,
    )
    return {"otpauthUri": mfa.provisioning_uri(secret, p.email), "secret": secret}


@router.post("/enable")
def enable(body: CodeIn, p: Principal = Depends(staff_pre_mfa)):
    snap = _ref(p.uid).get()
    data = snap.to_dict() if snap.exists else {}
    if data.get("enrolled"):
        raise HTTPException(409, "Two-step sign-in is already on for this account.")
    if not data.get("pendingSecretEnc"):
        raise HTTPException(400, "Start setup first.")
    _check_lock(data)
    key = get_data_key(p.uid)
    secret = crypto.decrypt_text(key, bytes(data["pendingSecretEnc"]), _ctx(p.uid))
    step = mfa.match_totp(secret, body.code, last_step=-1)
    if step is None:
        raise _fail(p.uid, data)

    codes = mfa.new_backup_codes()
    _ref(p.uid).set(
        {
            "secretEnc": crypto.encrypt_text(key, secret, _ctx(p.uid)),
            "pendingSecretEnc": None,
            "enrolled": True,
            "enrolledAt": SERVER_TIMESTAMP,
            "lastStep": step,
            "failures": 0,
            "lockedUntil": None,
            "backupCodes": [mfa.hash_code(p.uid, c) for c in codes],
        },
        merge=True,
    )
    return {"backupCodes": codes, "customToken": _custom_token(p.uid)}


@router.post("/verify")
def verify(body: CodeIn, p: Principal = Depends(staff_pre_mfa)):
    snap = _ref(p.uid).get()
    data = snap.to_dict() if snap.exists else {}
    if not data.get("enrolled"):
        raise HTTPException(400, "Two-step sign-in isn't set up yet.")
    _check_lock(data)

    code = body.code.strip()
    if len(mfa.normalise(code)) == 6 and mfa.normalise(code).isdigit():
        key = get_data_key(p.uid)
        secret = crypto.decrypt_text(key, bytes(data["secretEnc"]), _ctx(p.uid))
        step = mfa.match_totp(secret, code, last_step=int(data.get("lastStep", -1)))
        if step is None:
            raise _fail(p.uid, data)
        _ref(p.uid).update({"lastStep": step, "failures": 0, "lastVerifiedAt": SERVER_TIMESTAMP})
        return {"customToken": _custom_token(p.uid), "usedBackupCode": False}

    hashed = mfa.hash_code(p.uid, code)
    codes = list(data.get("backupCodes", []))
    used = list(data.get("usedBackupCodes", []))
    if hashed not in codes:
        raise _fail(p.uid, data, "backup_used" if hashed in used else "backup")
    codes.remove(hashed)
    _ref(p.uid).update(
        {"backupCodes": codes, "usedBackupCodes": used + [hashed], "failures": 0, "lastVerifiedAt": SERVER_TIMESTAMP}
    )
    return {"customToken": _custom_token(p.uid), "usedBackupCode": True, "backupCodesLeft": len(codes)}


@router.post("/signout-everywhere")
def signout_everywhere(p: Principal = Depends(staff)):
    """Revoke every session for this account, including the current one."""
    fb_auth().revoke_refresh_tokens(p.uid)
    return {"ok": True}


@router.post("/backup-codes")
def regenerate_backup_codes(body: CodeIn, p: Principal = Depends(staff)):
    """Replace backup codes; needs a fresh authenticator code."""
    snap = _ref(p.uid).get()
    data = snap.to_dict() if snap.exists else {}
    if not data.get("enrolled"):
        raise HTTPException(400, "Two-step sign-in isn't set up yet.")
    _check_lock(data)
    key = get_data_key(p.uid)
    secret = crypto.decrypt_text(key, bytes(data["secretEnc"]), _ctx(p.uid))
    step = mfa.match_totp(secret, body.code, last_step=int(data.get("lastStep", -1)))
    if step is None:
        raise _fail(p.uid, data)
    codes = mfa.new_backup_codes()
    _ref(p.uid).update(
        {"lastStep": step, "failures": 0, "backupCodes": [mfa.hash_code(p.uid, c) for c in codes], "usedBackupCodes": []}
    )
    return {"backupCodes": codes}
