"""Request authentication (design doc v2, sections 3.1, 3.14).

Every call carries a Firebase ID token. Therapists and admins additionally need
a verified email and the `mfa` claim, which the backend only adds (via a custom
token) after a correct authenticator or backup code. Therapist status is read
from Firestore on every call, so suspension takes effect immediately.
"""
from __future__ import annotations

import time
from dataclasses import dataclass, field

from fastapi import Depends, HTTPException, Request, status

from .firebase import db, fb_auth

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


def _unauthorized(msg="Please sign in again."):
    return HTTPException(status.HTTP_401_UNAUTHORIZED, msg)


def _forbidden(msg="You don't have access to this."):
    return HTTPException(status.HTTP_403_FORBIDDEN, msg)


def _verify(token: str) -> dict:
    try:
        return fb_auth().verify_id_token(token, check_revoked=True, clock_skew_seconds=TOKEN_CLOCK_SKEW_SECONDS)
    except fb_auth().RevokedIdTokenError:
        raise _unauthorized("Your session was ended. Please sign in again.")
    except Exception:
        raise _unauthorized()


def _decode(request: Request) -> dict:
    header = request.headers.get("Authorization", "")
    if not header.startswith("Bearer "):
        raise _unauthorized()
    return _verify(header[7:])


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
    return _principal(_decode(request))


def app_user(request: Request) -> Principal:
    """A client using the Android app (role=user). No 2FA for users (section 3.1)."""
    p = _principal(_decode(request))
    if p.role != "user":
        raise _forbidden()
    snap = db().collection("users").document(p.uid).get()
    p.name = (snap.to_dict() or {}).get("displayName", "") if snap.exists else ""
    return p


def staff_pre_mfa(request: Request) -> Principal:
    """Therapist or admin with verified email, before the TOTP step."""
    p = _principal(_decode(request))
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
    p = staff_pre_mfa(request)
    if not p.mfa:
        raise _forbidden("Two-step sign-in is required.")
    return p


def therapist(p: Principal = Depends(staff)) -> Principal:
    if p.role != "therapist":
        raise _forbidden()
    snap = db().collection("therapists").document(p.uid).get()
    if not snap.exists:
        raise _forbidden("Therapist account not found.")
    p.therapist = snap.to_dict()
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
    role = _decode(request).get("role", "")
    if role == "user":
        return app_user(request)
    if role == "therapist":
        return therapist(staff(request))
    raise _forbidden()


def recent_auth(p: Principal, minutes: int = 5) -> None:
    """Sensitive changes need a sign-in within the last 5 minutes (section 3.1)."""
    if time.time() - p.auth_time > minutes * 60:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Please sign in again to make this change.")
