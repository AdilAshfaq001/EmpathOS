"""Admin console: credential review, suspension, audit log (design doc v2,
sections 3.14, 9.3). Admins never see wellness data, notes or guidance rules.
"""
from __future__ import annotations

from datetime import date, datetime, timezone
from typing import Literal

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from fastapi.responses import Response
from google.cloud.firestore_v1 import DELETE_FIELD
from pydantic import BaseModel, Field

from .. import appointments as ap
from .. import audit, booking, crypto, filestore, licenses, reliability
from ..config import get_settings
from ..firebase import SERVER_TIMESTAMP, db, fb_auth
from ..keys import get_data_key
from ..security import (
    NEEDS_INFO,
    REJECTED,
    SUBMITTED,
    SUSPENDED,
    UNDER_REVIEW,
    VERIFIED,
    Principal,
    admin,
)
from .therapists import BADGES, REQUIRED_FILES

router = APIRouter(prefix="/admin", tags=["admin"])

BUCKETS = {
    "waiting": [SUBMITTED, UNDER_REVIEW],
    "needs_info": [NEEDS_INFO],
    "done": [VERIFIED, REJECTED],
}


def _tref(tid: str):
    return db().collection("therapists").document(tid)


def _therapist(tid: str) -> dict:
    snap = _tref(tid).get()
    if not snap.exists:
        raise HTTPException(404, "Therapist not found.")
    return snap.to_dict()


def _case(tid: str, t: dict):
    cid = t.get("currentCaseId")
    if not cid:
        raise HTTPException(404, "No credentials have been submitted.")
    ref = _tref(tid).collection("credentials").document(cid)
    snap = ref.get()
    if not snap.exists:
        raise HTTPException(404, "Case not found.")
    return ref, snap.to_dict()


def _name(t: dict) -> str:
    return t.get("profile", {}).get("fullName", "")


# ---------------------------------------------------------------- queue
@router.get("/cases")
def list_cases(bucket: Literal["waiting", "needs_info", "done"] = "waiting", p: Principal = Depends(admin)):
    out = []
    for snap in db().collection("therapists").where("verificationStatus", "in", BUCKETS[bucket]).stream():
        t = snap.to_dict()
        case = None
        if t.get("currentCaseId"):
            cs = _tref(snap.id).collection("credentials").document(t["currentCaseId"]).get()
            case = cs.to_dict() if cs.exists else None
        required = REQUIRED_FILES.get(t.get("profession"), set())
        have = set((case or {}).get("fileIds", {}).keys()) & required
        out.append(
            {
                "therapistId": snap.id,
                "name": _name(t),
                "profession": t.get("profession"),
                "status": t.get("verificationStatus"),
                "submittedAt": (case or {}).get("submittedAt"),
                "decidedAt": (case or {}).get("decidedAt"),
                "documents": {"have": len(have), "required": len(required)},
            }
        )
    # Oldest first for the waiting queue, newest first otherwise
    out.sort(key=lambda r: r["submittedAt"] or datetime.min.replace(tzinfo=timezone.utc), reverse=bucket == "done")
    renewals = db().collection("therapists").where("renewalWaiting", "==", True).count().get()[0][0].value
    return {"cases": out, "counts": {**{b: _count(s) for b, s in BUCKETS.items()}, "renewals": int(renewals)}}


def _count(statuses: list[str]) -> int:
    q = db().collection("therapists").where("verificationStatus", "in", statuses)
    return int(q.count().get()[0][0].value)


# ---------------------------------------------------------------- case detail
@router.get("/cases/{tid}")
def get_case(tid: str, p: Principal = Depends(admin)):
    t = _therapist(tid)
    ref, c = _case(tid, t)
    if t.get("verificationStatus") == SUBMITTED:
        ref.update({"status": UNDER_REVIEW, "reviewer": p.uid, "openedAt": SERVER_TIMESTAMP})
        _tref(tid).update({"verificationStatus": UNDER_REVIEW, "updatedAt": SERVER_TIMESTAMP})
        audit.log(p, "Opened review case", "therapist", tid, _name(t))
        t["verificationStatus"] = c["status"] = UNDER_REVIEW

    key = get_data_key(tid)
    cnic = crypto.decrypt_text(key, bytes(c["cnicEncrypted"]), f"cnic:{ref.path}")
    files = []
    for kind, fid in c.get("fileIds", {}).items():
        fs = _tref(tid).collection("files").document(fid).get()
        if fs.exists:
            d = fs.to_dict()
            files.append({"id": fid, "kind": kind, "name": d["name"], "mime": d["mime"], "size": d["size"]})
    evidence = [
        {"id": e.id, "name": e.get("name"), "mime": e.get("mime")}
        for e in db().collection("evidence").document(ref.id).collection("files").stream()
    ]
    private = _tref(tid).collection("private").document("account").get()
    return {
        "therapistId": tid,
        "name": _name(t),
        "email": private.get("email") if private.exists else None,
        "phone": private.get("phone") if private.exists else None,
        "profession": t.get("profession"),
        "status": t.get("verificationStatus"),
        "case": {
            "id": ref.id,
            "track": c["track"],
            "fields": c["fields"],
            "cnic": cnic,  # full CNIC only for admins (section 3.14)
            "status": c["status"],
            "reason": c.get("reason"),
            "checks": c.get("checks", {}),
            "submittedAt": c.get("submittedAt"),
            "previousCaseId": c.get("previousCaseId"),
        },
        "files": files,
        "evidence": evidence,
    }


@router.get("/therapists/{tid}/files/{fid}")
def view_file(tid: str, fid: str, p: Principal = Depends(admin)):
    t = _therapist(tid)
    try:
        meta, data = filestore.load(_tref(tid), get_data_key(tid), fid)
    except FileNotFoundError:
        raise HTTPException(404, "File not found.")
    audit.log(p, "Viewed document", "therapist", tid, f"{_name(t)} · {meta.get('kind')}")
    return Response(
        content=data,
        media_type=meta["mime"],
        headers={"Cache-Control": "no-store", "Content-Disposition": f'inline; filename="{meta.get("kind")}"'},
    )


@router.post("/cases/{tid}/evidence", status_code=201)
async def upload_evidence(tid: str, file: UploadFile = File(...), p: Principal = Depends(admin)):
    """Screenshot of the PMDC register or HEC result, stored encrypted."""
    t = _therapist(tid)
    ref, _ = _case(tid, t)
    data = await file.read(get_settings().max_upload_bytes + 1)
    parent = db().collection("evidence").document(ref.id)
    parent.set({"therapistId": tid, "caseId": ref.id}, merge=True)
    try:
        stored = filestore.store(parent, get_data_key(tid), data, file.filename or "evidence", {"uploadedBy": p.uid})
    except filestore.FileRejected as e:
        raise HTTPException(400, str(e))
    audit.log(p, "Attached evidence", "therapist", tid, _name(t), evidence_path=f"evidence/{ref.id}/files/{stored.id}")
    return {"id": stored.id, "name": stored.name, "mime": stored.mime}


@router.get("/cases/{tid}/evidence/{eid}")
def view_evidence(tid: str, eid: str, p: Principal = Depends(admin)):
    t = _therapist(tid)
    ref, _ = _case(tid, t)
    try:
        meta, data = filestore.load(db().collection("evidence").document(ref.id), get_data_key(tid), eid)
    except FileNotFoundError:
        raise HTTPException(404, "File not found.")
    return Response(content=data, media_type=meta["mime"], headers={"Cache-Control": "no-store"})


# ---------------------------------------------------------------- decision
class DecisionIn(BaseModel):
    decision: Literal["Verified", "Needs more information", "Rejected"]
    reason: str = Field(min_length=5, max_length=1000)
    checks: dict[str, bool] = {}
    licenseExpiry: date | None = None  # PMDC registration validity (psychiatrists)


@router.post("/cases/{tid}/decision")
def decide(tid: str, body: DecisionIn, p: Principal = Depends(admin)):
    t = _therapist(tid)
    ref, c = _case(tid, t)
    if t.get("verificationStatus") not in (SUBMITTED, UNDER_REVIEW):
        raise HTTPException(409, "This case has already been decided.")
    reason = body.reason.strip()
    if len(reason) < 5:
        raise HTTPException(400, "Write a reason for the audit log.")

    expiry = None
    if body.decision == VERIFIED:
        evidence = list(db().collection("evidence").document(ref.id).collection("files").limit(1).stream())
        if not evidence:
            raise HTTPException(400, "Attach a screenshot of the PMDC or HEC check before verifying.")
        if t.get("profession") == "psychiatrist":
            if not body.licenseExpiry or body.licenseExpiry <= date.today():
                raise HTTPException(400, "Enter the PMDC registration's validity date.")
            expiry = datetime.combine(body.licenseExpiry, datetime.min.time(), tzinfo=timezone.utc)

    batch = db().batch()
    batch.update(
        ref,
        {"status": body.decision, "reason": reason, "checks": body.checks, "reviewer": p.uid, "decidedAt": SERVER_TIMESTAMP},
    )
    tupdate = {"verificationStatus": body.decision, "updatedAt": SERVER_TIMESTAMP, "decisionReason": reason}
    if body.decision == VERIFIED:
        tupdate.update({"verifiedAt": SERVER_TIMESTAMP, "badge": BADGES[t["profession"]], "licenseExpiry": expiry,
                        "decisionReason": DELETE_FIELD})  # the doc becomes public: keep no review notes on it
    batch.update(_tref(tid), tupdate)
    batch.set(
        db().collection("notifications").document(),
        {
            "recipientId": tid,
            "type": "verification",
            "payload": {"status": body.decision, "reason": reason if body.decision != VERIFIED else ""},
            "createdAt": SERVER_TIMESTAMP,
            "readAt": None,
        },
    )
    batch.commit()
    if body.decision == VERIFIED:
        reliability.inherit(tid)  # a running suspension follows the CNIC to a new account
    audit.log(
        p,
        f"Decision: {body.decision}",
        "therapist",
        tid,
        _name(t),
        reason=reason,
        evidence_path=f"evidence/{ref.id}",
        extra={"checks": body.checks},
    )
    return {"status": body.decision}


# ---------------------------------------------------------------- PMDC renewals (app/licenses.py)
def _renewal(tid: str, t: dict) -> dict:
    snap = licenses.renewal_ref(tid).get()
    if not snap.exists:
        raise HTTPException(404, "No renewal has been sent.")
    return {"therapistId": tid, "name": _name(t), "expiry": t.get("licenseExpiry"),
            "expired": licenses.expired(t, ap.now()), **snap.to_dict()}


@router.get("/renewals")
def list_renewals(p: Principal = Depends(admin)):
    rows = [_renewal(s.id, s.to_dict()) for s in
            db().collection("therapists").where("renewalWaiting", "==", True).stream()]
    rows.sort(key=lambda r: r["submittedAt"])  # oldest first
    return {"renewals": rows}


@router.get("/renewals/{tid}")
def get_renewal(tid: str, p: Principal = Depends(admin)):
    t = _therapist(tid)
    r = _renewal(tid, t)
    fs = _tref(tid).collection("files").document(r["fileId"]).get()
    _, c = _case(tid, t)
    return {**r, "fields": c["fields"],
            "file": {"id": fs.id, "kind": "pmdc_renewal", "name": fs.get("name"), "mime": fs.get("mime")}}


class RenewalIn(BaseModel):
    approve: bool
    reason: str = Field(min_length=5, max_length=1000)
    licenseExpiry: date | None = None
    registerChecked: bool = False  # the admin looked the number up on the PMDC register


@router.post("/renewals/{tid}/decision")
def decide_renewal(tid: str, body: RenewalIn, p: Principal = Depends(admin)):
    t = _therapist(tid)
    reason = body.reason.strip()
    if not t.get("renewalWaiting"):
        raise HTTPException(409, "This renewal has already been decided.")
    if len(reason) < 5:
        raise HTTPException(400, "Write a reason for the audit log.")
    if not body.approve:
        out = licenses.decline(tid, reason)
    else:
        if not body.registerChecked:
            raise HTTPException(400, "Check the registration on the PMDC register first.")
        if not body.licenseExpiry or body.licenseExpiry <= max(date.today(), t["licenseExpiry"].date()):
            raise HTTPException(400, "Enter the new validity date. It must be later than the current one.")
        out = licenses.approve(tid, t, body.licenseExpiry)
    audit.log(p, f"PMDC renewal: {out['status']}", "therapist", tid, _name(t), reason=reason)
    return out


# ---------------------------------------------------------------- therapists
@router.get("/therapists")
def list_therapists(status: str | None = Query(None), p: Principal = Depends(admin)):
    q = db().collection("therapists")
    q = q.where("verificationStatus", "==", status) if status else q.where(
        "verificationStatus", "in", [VERIFIED, SUSPENDED, "Expired"]
    )
    rows = []
    for snap in q.stream():
        t = snap.to_dict()
        rows.append(
            {
                "therapistId": snap.id,
                "name": _name(t),
                "profession": t.get("profession"),
                "verifiedWith": "PMDC" if t.get("profession") == "psychiatrist" else "HEC",
                "verifiedAt": t.get("verifiedAt"),
                "status": t.get("verificationStatus"),
                "licenseExpiry": t.get("licenseExpiry"),
                "licenseExpired": licenses.expired(t, ap.now()),
                "published": t.get("published", False),
                "rating": t.get("rating"),
            }
        )
    rows.sort(key=lambda r: r["name"].lower())
    return {"therapists": rows}


class ReasonIn(BaseModel):
    reason: str = Field(min_length=5, max_length=1000)


@router.post("/therapists/{tid}/suspend")
def suspend(tid: str, body: ReasonIn, p: Principal = Depends(admin)):
    """Hide profile, revoke sessions, cancel open appointments (paid ones are refunded
    in full), end guidance. Not the same as a reliability suspension, which only
    stops new bookings (reliability.py)."""
    t = _therapist(tid)
    if t.get("verificationStatus") == SUSPENDED:
        raise HTTPException(409, "Already suspended.")
    now = datetime.now(timezone.utc)
    _tref(tid).update(
        {"verificationStatus": SUSPENDED, "statusBeforeSuspension": t.get("verificationStatus"), "published": False,
         "suspendedAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP}
    )
    fb_auth().revoke_refresh_tokens(tid)

    cancelled = booking.close_for_admin(tid, now)

    for g in db().collection("guidance").where("therapistId", "==", tid).stream():
        g.reference.update({"status": "ended", "endedReason": "therapist_suspended", "updatedAt": SERVER_TIMESTAMP})
        for r in g.reference.collection("rules").where("active", "==", True).stream():
            r.reference.update({"active": False, "updatedAt": SERVER_TIMESTAMP})

    audit.log(p, "Suspended therapist", "therapist", tid, _name(t), reason=body.reason,
              extra={"appointmentsCancelled": cancelled})
    return {"status": SUSPENDED, "appointmentsCancelled": cancelled}


@router.post("/therapists/{tid}/restore")
def restore(tid: str, body: ReasonIn, p: Principal = Depends(admin)):
    t = _therapist(tid)
    if t.get("verificationStatus") != SUSPENDED:
        raise HTTPException(409, "This therapist is not suspended.")
    prev = t.get("statusBeforeSuspension") or VERIFIED
    _tref(tid).update({"verificationStatus": prev, "suspendedAt": None, "updatedAt": SERVER_TIMESTAMP})
    audit.log(p, "Restored therapist", "therapist", tid, _name(t), reason=body.reason)
    return {"status": prev}


# ---------------------------------------------------------------- audit log
@router.get("/audit")
def audit_log(limit: int = Query(50, ge=1, le=200), before: datetime | None = None, p: Principal = Depends(admin)):
    q = db().collection("auditLog").order_by("at", direction="DESCENDING")
    if before:
        q = q.where("at", "<", before)
    rows = []
    for snap in q.limit(limit).stream():
        d = snap.to_dict()
        rows.append({"id": snap.id, **{k: d.get(k) for k in
                     ("at", "actorName", "actorRole", "action", "targetType", "targetId", "targetLabel", "reason")}})
    return {"entries": rows, "next": rows[-1]["at"] if len(rows) == limit else None}
