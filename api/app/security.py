"""Request authentication (design doc v2, sections 3.1, 3.14).

Every call carries a Firebase ID token. Therapists and admins additionally need
a verified email and the `mfa` claim, which the backend only adds (via a custom
token) after a correct authenticator or backup code. Therapist status is read
from Firestore on every change (POST, PUT, DELETE), so a suspension stops those
at once; plain reads may use a check up to `auth_cache_seconds` old (see
`_authenticate`).
"""
from __future__ import annotations

import threading
import time
from dataclasses import dataclass, field

from fastapi import Depends, HTTPException, Request, status

from .config import get_settings
from .firebase import db, fb_auth, together

STAFF_ROLES = {"therapist", "admin"}

# Firebase stamps ID tokens with Google's clock and, by default, rejects a token "used too early" if
# this server's clock is even a fraction of a second behind. Tolerate a small difference (this also
# lets a token through up to this long after it expires; revocation is still checked on every call).
TOKEN_CLOCK_SKEW_SECONDS = 10

# Therapist verification statuses (section 3.14)
DRAFT = "Draft"
SUBMITTED = "Submitted"
UNDER_REVIEW = "Under review"
NEEDS_INFO = "Needs more information"
VERIFIED = "Verified"
REJECTED = "Rejected"
EXPIRED = "Expired"
SUSPENDED = "Suspended"


@dataclass
class Principal:
    uid: str
    role: str
    email: str
    email_verified: bool
    mfa: bool
    auth_time: int
    name: str = ""
    claims: dict = field(default_factory=dict)
    therapist: dict | None = None  # therapists/{uid} data, for therapists
    account: object = None  # their users/{uid} or therapists/{uid} snapshot, read with the sign-in check


def _unauthorized(msg="Please sign in again."):
    return HTTPException(status.HTTP_401_UNAUTHORIZED, msg)


def _forbidden(msg="You don't have access to this."):
    return HTTPException(status.HTTP_403_FORBIDDEN, msg)


def _verify(token: str, check_revoked: bool = True) -> dict:
    try:
        return fb_auth().verify_id_token(token, check_revoked=check_revoked, clock_skew_seconds=TOKEN_CLOCK_SKEW_SECONDS)
    except fb_auth().RevokedIdTokenError:
        raise _unauthorized("Your session was ended. Please sign in again.")
    except Exception:
        raise _unauthorized()


_ACCOUNTS = {"user": "users", "therapist": "therapists"}


# Reads reuse a recent sign-in check: token -> (good until, claims, account snapshot).
# Every change (any method but GET) checks afresh and forgets that person's entries,
# so a write always sees the current account, and the next read does too.
_checked: dict[str, tuple[float, dict, object]] = {}
_checked_lock = threading.Lock()
_clock = time.time  # tests move it


def forget(uid: str | None = None) -> None:
    """Drop remembered sign-in checks: one person's, or everyone's."""
    with _checked_lock:
        if uid is None:
            _checked.clear()
        else:
            for k in [k for k, v in _checked.items() if v[1].get("uid") == uid]:
                del _checked[k]


def _authenticate(request: Request) -> Principal:
    """Whose token this is. Checking that it wasn't revoked and reading the account's
    document are both a trip to Google, so they go together; a revoked token still
    ends in a 401 whatever the document says. A read (GET) may reuse the answer from
    the last `auth_cache_seconds`: that saves the trip on most clicks."""
    started = time.perf_counter()
    try:
        p = _check(request)
        request.state.uid = p.uid  # so the timing middleware can forget it after a change
        return p
    finally:
        # how long the check took, for the Server-Timing header
        request.state.auth_ms = (time.perf_counter() - started) * 1000


def _check(request: Request) -> Principal:
    header = request.headers.get("Authorization", "")
    if not header.startswith("Bearer "):
        raise _unauthorized()
    token = header[7:]
    claims = _verify(token, check_revoked=False)  # signature and expiry: no network needed
    col = _ACCOUNTS.get(claims.get("role", ""))
    if not col:
        return _principal(_verify(token))
    keep = get_settings().auth_cache_seconds
    reading = request.method == "GET"
    if not reading:
        forget(claims["uid"])
    elif keep > 0:
        with _checked_lock:
            hit = _checked.get(token)
        if hit and hit[0] > _clock():
            p = _principal(hit[1])
            p.account = hit[2]
            return p
    claims, account = together(lambda read: read(), (
        lambda: _verify(token), lambda: db().collection(col).document(claims["uid"]).get()))
    if reading and keep > 0:
        with _checked_lock:
            if len(_checked) > 2000:
                _checked.clear()
            # never past the token's own expiry
            until = _clock() + keep
            if claims.get("exp"):
                until = min(until, float(claims["exp"]))
            _checked[token] = (until, claims, account)
    p = _principal(claims)
    p.account = account
    return p


def bearer_principal(authorization: str) -> Principal:
    """Who an `Authorization: Bearer <ID token>` header belongs to, for routes that
    can't use a dependency on Request (WebSockets). Raises 401 like the others."""
    if not authorization.startswith("Bearer "):
        raise _unauthorized()
    return _principal(_verify(authorization[7:]))


def _principal(claims: dict) -> Principal:
    return Principal(
        uid=claims["uid"],
        role=claims.get("role", ""),
        email=claims.get("email", ""),
        email_verified=bool(claims.get("email_verified")),
        mfa=bool(claims.get("mfa")),
        auth_time=int(claims.get("auth_time", 0)),
        name=claims.get("name", ""),
        claims=claims,
    )


def signed_in(request: Request) -> Principal:
    """Any valid Firebase session (used to give a brand-new app account its role)."""
    return _authenticate(request)


def app_user(request: Request) -> Principal:
    """A client using the Android app (role=user). No 2FA for users (section 3.1)."""
    return _app_user(_authenticate(request))


def _app_user(p: Principal) -> Principal:
    if p.role != "user":
        raise _forbidden()
    p.name = (p.account.to_dict() or {}).get("displayName", "") if p.account.exists else ""
    return p


def staff_pre_mfa(request: Request) -> Principal:
    """Therapist or admin with verified email, before the TOTP step."""
    return _staff_pre_mfa(_authenticate(request))


def _staff_pre_mfa(p: Principal) -> Principal:
    if p.role not in STAFF_ROLES:
        raise _forbidden()
    if not p.email_verified:
        # The browser may still hold a token minted before the link was clicked.
        # Trust the account record, which updates immediately.
        try:
            p.email_verified = bool(fb_auth().get_user(p.uid).email_verified)
        except Exception:
            p.email_verified = False
        if not p.email_verified:
            raise _forbidden("Please verify your email first.")
    return p


def staff(request: Request) -> Principal:
    return _staff(_authenticate(request))


def _staff(p: Principal) -> Principal:
    p = _staff_pre_mfa(p)
    if not p.mfa:
        raise _forbidden("Two-step sign-in is required.")
    return p


def therapist(p: Principal = Depends(staff)) -> Principal:
    if p.role != "therapist":
        raise _forbidden()
    if not p.account.exists:
        raise _forbidden("Therapist account not found.")
    p.therapist = p.account.to_dict()
    p.name = p.therapist.get("profile", {}).get("fullName", p.name)
    if p.therapist.get("verificationStatus") == SUSPENDED:
        raise _forbidden("This account is suspended.")
    return p


def verified_therapist(p: Principal = Depends(therapist)) -> Principal:
    if p.therapist.get("verificationStatus") != VERIFIED:
        raise _forbidden("Your account must be verified first.")
    return p


def admin(p: Principal = Depends(staff)) -> Principal:
    if p.role != "admin":
        raise _forbidden()
    p.name = p.name or p.email
    return p


def participant(request: Request) -> Principal:
    """Either side of an appointment: an app user, or a therapist with 2FA."""
    p = _authenticate(request)
    if p.role == "user":
        return _app_user(p)
    if p.role == "therapist":
        return therapist(_staff(p))
    raise _forbidden()


def recent_auth(p: Principal, minutes: int = 5) -> None:
    """Sensitive changes need a sign-in within the last 5 minutes (section 3.1)."""
    if time.time() - p.auth_time > minutes * 60:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Please sign in again to make this change.")
