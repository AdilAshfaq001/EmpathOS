"""TOTP + backup-code logic (pure functions, unit-tested)."""
from __future__ import annotations

import hashlib
import hmac
import secrets
import time

import pyotp

ISSUER = "EmpathOS"
STEP = 30
BACKUP_CODE_COUNT = 10


def new_secret() -> str:
    return pyotp.random_base32()


def provisioning_uri(secret: str, email: str) -> str:
    return pyotp.TOTP(secret).provisioning_uri(name=email, issuer_name=ISSUER)


def normalise(code: str) -> str:
    return "".join(ch for ch in code if ch.isalnum()).lower()


def match_totp(secret: str, code: str, last_step: int, now: float | None = None) -> int | None:
    """Return the matched time step if `code` is valid and newer than last_step.

    Accepts the current step and one step either side (clock drift). Refusing
    steps <= last_step stops the same code being used twice.
    """
    code = normalise(code)
    if len(code) != 6 or not code.isdigit():
        return None
    totp = pyotp.TOTP(secret)
    now = time.time() if now is None else now
    current = int(now // STEP)
    for step in (current - 1, current, current + 1):
        if step > last_step and hmac.compare_digest(totp.at(step * STEP), code):
            return step
    return None


def new_backup_codes() -> list[str]:
    """Ten codes like 'k3f9-x2mp'. Shown once; only hashes are stored."""
    alphabet = "abcdefghjkmnpqrstuvwxyz23456789"
    return [
        "".join(secrets.choice(alphabet) for _ in range(4)) + "-" + "".join(secrets.choice(alphabet) for _ in range(4))
        for _ in range(BACKUP_CODE_COUNT)
    ]


def hash_code(uid: str, code: str) -> str:
    return hashlib.sha256(f"{uid}:{normalise(code)}".encode()).hexdigest()
