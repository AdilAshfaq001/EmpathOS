"""Therapist sign-up and credential submission (design doc v2, section 3.14)."""
from __future__ import annotations

import re
from datetime import datetime, timedelta, timezone
from typing import Literal

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile
from pydantic import BaseModel, EmailStr, Field, field_validator

from .. import appointments as ap
from .. import audit, crypto, filestore, licenses, reliability
from ..config import get_settings
from ..firebase import SERVER_TIMESTAMP, db, fb_auth
from ..keys import get_data_key
from ..security import DRAFT, NEEDS_INFO, SUBMITTED, VERIFIED, Principal, app_user, therapist
from ..slots import slot_booked
from .profile import agreed_to_rules

router = APIRouter(prefix="/therapists", tags=["therapists"])

Profession = Literal["psychiatrist", "clinical_psychologist"]

BADGES = {
    "psychiatrist": "License verified with PMDC",
    "clinical_psychologist": "Degree verified with HEC",
}

COMMON_FILES = {"cnic_front", "cnic_back", "selfie"}
REQUIRED_FILES = {
    "psychiatrist": COMMON_FILES | {"qualification_certificate"},
    "clinical_psychologist": COMMON_FILES | {"attested_degree"},
}
OPTIONAL_FILES = {"psychiatrist": set(), "clinical_psychologist": {"experience_certificate"}}
ALL_KINDS = set().union(*REQUIRED_FILES.values(), *OPTIONAL_FILES.values())

CNIC_RE = re.compile(r"^\d{5}-\d{7}-\d$")
PHONE_RE = re.compile(r"^\+?[\d ]{10,16}$")


def mask_cnic(cnic: str) -> str:
    return f"{cnic[:5]}-***-{cnic[-1]}"


# ---------------------------------------------------------------- register
class RegisterIn(BaseModel):
    fullName: str = Field(min_length=3, max_length=80)
    email: EmailStr
    password: str = Field(min_length=12, max_length=128)
    phone: str
    profession: Profession

    @field_validator("phone")
    @classmethod
    def _phone(cls, v: str) -> str:
        v = v.strip()
        if not PHONE_RE.match(v):
            raise ValueError("Enter a phone number with digits, spaces and an optional leading +.")
        return v


@router.post("/register", status_code=201)
def register(body: RegisterIn):
    """Create the account with role=therapist and status Draft.

    The client then signs in and sends the verification email.
    """
    a = fb_auth()
    try:
        user = a.create_user(email=body.email, password=body.password, display_name=body.fullName)
    except a.EmailAlreadyExistsError:
        raise HTTPException(409, "An account with this email already exists. Try signing in.")
    a.set_custom_user_claims(user.uid, {"role": "therapist"})

    batch = db().batch()
    tref = db().collection("therapists").document(user.uid)
    batch.set(
        tref,
        {
            "profile": {"fullName": body.fullName},
            "profession": body.profession,
            "verificationStatus": DRAFT,
            "published": False,
            "createdAt": SERVER_TIMESTAMP,
            "updatedAt": SERVER_TIMESTAMP,
        },
    )
    batch.set(tref.collection("private").document("account"), {"email": body.email, "phone": body.phone})
    batch.commit()
    return {"uid": user.uid}


# ---------------------------------------------------------------- application
def _files_ref(uid: str):
    return db().collection("therapists").document(uid).collection("files")


def _current_files(uid: str) -> dict[str, dict]:
    """Latest non-superseded credential file per kind."""
    out: dict[str, dict] = {}
    for snap in _files_ref(uid).where("purpose", "==", "credential").stream():
        d = snap.to_dict()
        if d.get("superseded"):
            continue
        out[d["kind"]] = {"id": snap.id, "kind": d["kind"], "name": d["name"], "size": d["size"], "mime": d["mime"]}
    return out


@router.get("/me/application")
def my_application(p: Principal = Depends(therapist)):
    t = p.therapist
    case = None
    if t.get("currentCaseId"):
        snap = db().collection("therapists").document(p.uid).collection("credentials").document(t["currentCaseId"]).get()
        if snap.exists:
            c = snap.to_dict()
            case = {
                "id": snap.id,
                "track": c["track"],
                "fields": c["fields"],
                "cnicMasked": c.get("cnicMasked"),
                "status": c["status"],
                "reason": c.get("reason") if c["status"] in (NEEDS_INFO, "Rejected") else None,
                "submittedAt": c.get("submittedAt"),
                "decidedAt": c.get("decidedAt"),
            }
    return {
        "verificationStatus": t.get("verificationStatus"),
        "profession": t.get("profession"),
        "case": case,
        "files": list(_current_files(p.uid).values()),
        "requiredFiles": sorted(REQUIRED_FILES[t.get("profession", "clinical_psychologist")]),
        "optionalFiles": sorted(OPTIONAL_FILES[t.get("profession", "clinical_psychologist")]),
        "maxUploadBytes": get_settings().max_upload_bytes,
    }


def _can_edit(p: Principal) -> None:
    if p.therapist.get("verificationStatus") not in (DRAFT, NEEDS_INFO):
        raise HTTPException(409, "Your credentials are already with the review team.")


@router.post("/me/credentials/files", status_code=201)
async def upload_credential_file(
    kind: str = Form(...),
    file: UploadFile = File(...),
    p: Principal = Depends(therapist),
):
    _can_edit(p)
    if kind not in ALL_KINDS:
        raise HTTPException(400, "Unknown document type.")
    data = await file.read(get_settings().max_upload_bytes + 1)
    parent = db().collection("therapists").document(p.uid)
    try:
        stored = filestore.store(
            parent,
            get_data_key(p.uid),
            data,
            file.filename or kind,
            {"purpose": "credential", "kind": kind, "caseId": None, "superseded": False},
        )
    except filestore.FileRejected as e:
        raise HTTPException(400, str(e))

    # Supersede the previous file of this kind. Unsubmitted ones are deleted;
    # files attached to an earlier case are kept as evidence for the audit trail.
    for snap in _files_ref(p.uid).where("kind", "==", kind).stream():
        if snap.id == stored.id:
            continue
        d = snap.to_dict()
        if d.get("purpose") != "credential" or d.get("superseded"):
            continue
        if d.get("caseId"):
            snap.reference.update({"superseded": True})
        else:
            filestore.delete(parent, snap.id)
    return {"id": stored.id, "kind": kind, "name": stored.name, "size": stored.size, "mime": stored.mime}


# ---------------------------------------------------------------- renewing the PMDC registration
@router.post("/me/renewal", status_code=201)
async def send_renewal(file: UploadFile = File(...), p: Principal = Depends(therapist)):
    """The renewed PMDC certificate, for an admin to check (app/licenses.py). The therapist
    stays verified meanwhile. Its status and any reason are in private/renewal."""
    why = licenses.renewal_block(p.therapist, ap.now())
    if why:
        raise HTTPException(409, why)
    data = await file.read(get_settings().max_upload_bytes + 1)
    try:
        stored = filestore.store(db().collection("therapists").document(p.uid), get_data_key(p.uid), data,
                                 file.filename or "PMDC renewal", {"purpose": "renewal", "kind": "pmdc_renewal"})
    except filestore.FileRejected as e:
        raise HTTPException(400, str(e))
    licenses.submit(p.uid, {"id": stored.id, "name": stored.name})
    audit.log(p, "Sent PMDC renewal", "therapist", p.uid, p.name)
    return {"status": licenses.WAITING}


# ---------------------------------------------------------------- submit
YEAR_NOW = datetime.now(timezone.utc).year


class PmdcFields(BaseModel):
    pmdcNumber: str = Field(min_length=3, max_length=20)
    nameOnPmdc: str = Field(min_length=3, max_length=80)
    qualification: Literal["FCPS Psychiatry", "MCPS Psychiatry", "MD Psychiatry"]
    institution: str = Field(min_length=3, max_length=120)
    year: int = Field(ge=1960, le=YEAR_NOW)


class HecFields(BaseModel):
    degree: Literal[
        "MS Clinical Psychology",
        "MPhil Clinical Psychology",
        "PhD Clinical Psychology",
        "BS Psychology + ADCP",
        "BS Psychology + PGD Clinical Psychology",
    ]
    university: str = Field(min_length=3, max_length=120)
    year: int = Field(ge=1960, le=YEAR_NOW)
    attestationType: Literal["Paper attestation (stamp)", "HEC e-attestation"]
    hecStampNumber: str = Field(min_length=3, max_length=40)


class SubmitIn(BaseModel):
    cnic: str
    pmdc: PmdcFields | None = None
    hec: HecFields | None = None

    @field_validator("cnic")
    @classmethod
    def _cnic(cls, v: str) -> str:
        v = v.strip()
        if not CNIC_RE.match(v):
            raise ValueError("Enter your CNIC as 12345-1234567-1.")
        return v


@router.post("/me/credentials", status_code=201)
def submit_credentials(body: SubmitIn, p: Principal = Depends(therapist)):
    _can_edit(p)
    profession = p.therapist.get("profession")
    fields = body.pmdc if profession == "psychiatrist" else body.hec
    if fields is None:
        raise HTTPException(400, "Fill in the credential details for your track.")

    files = _current_files(p.uid)
    missing = REQUIRED_FILES[profession] - files.keys()
    if missing:
        raise HTTPException(400, f"Upload all required documents first ({', '.join(sorted(missing))}).")

    tref = db().collection("therapists").document(p.uid)
    case_ref = tref.collection("credentials").document()
    key = get_data_key(p.uid)
    cnic_hash = reliability.link_identity(p.uid, body.cnic)  # a suspension follows the person, not the account
    batch = db().batch()
    batch.set(
        case_ref,
        {
            "track": "PMDC" if profession == "psychiatrist" else "HEC",
            "fields": fields.model_dump(),
            "cnicEncrypted": crypto.encrypt_text(key, body.cnic, f"cnic:{case_ref.path}"),
            "cnicMasked": mask_cnic(body.cnic),
            "cnicHash": cnic_hash,
            "fileIds": {k: v["id"] for k, v in files.items()},
            "status": SUBMITTED,
            "submittedAt": SERVER_TIMESTAMP,
            "previousCaseId": p.therapist.get("currentCaseId"),
        },
    )
    for f in files.values():
        batch.update(_files_ref(p.uid).document(f["id"]), {"caseId": case_ref.id})
    batch.update(
        tref,
        {"verificationStatus": SUBMITTED, "currentCaseId": case_ref.id, "submittedAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP},
    )
    batch.commit()
    audit.log(p, "Submitted credentials", "therapist", p.uid, p.name, extra={"documents": len(files)})
    return {"caseId": case_ref.id, "status": SUBMITTED}


# ---------------------------------------------------------------- taking bookings
def not_bookable(t: dict | None, at: datetime) -> str | None:
    """Why a client can't send this therapist a new request, or None."""
    if not t or t.get("verificationStatus") != VERIFIED or not t.get("published") or licenses.expired(t, at):
        return "This therapist isn't taking bookings."
    if not (t.get("profile") or {}).get("sessionFee") or not agreed_to_rules(t) or reliability.paused(t, at):
        return "This therapist isn't taking new bookings right now."
    return None


FREE_AROUND = timedelta(hours=24)


@router.get("/free-around")
def free_around(at: datetime, exclude: str = "", p: Principal = Depends(app_user)):
    """Other therapists with an open time within a day of `at`, closest first. Shown
    when a therapist cancels or misses a session (policy section 7)."""
    if at.tzinfo is None:
        at = at.replace(tzinfo=timezone.utc)
    now = ap.now()
    out = []
    for snap in db().collection("therapists").where("published", "==", True).stream():
        t = snap.to_dict()
        if snap.id == exclude or not_bookable(t, now):
            continue
        best = None
        for s in (snap.reference.collection("availability").where("start", ">=", max(now, at - FREE_AROUND))
                  .where("start", "<=", max(now, at) + FREE_AROUND).stream()):
            d = s.to_dict()
            if d["start"] > now and not slot_booked(d) and (best is None or abs(d["start"] - at) < abs(best["start"] - at)):
                best = {"slotId": s.id, "start": d["start"], "end": d["end"]}
        if best:
            prof = t["profile"]
            out.append({"therapistId": snap.id, "name": prof.get("fullName", ""), "title": prof.get("title", ""),
                        "fee": prof["sessionFee"], **best})
    out.sort(key=lambda r: abs(r["start"] - at))
    return {"therapists": out[:5]}
