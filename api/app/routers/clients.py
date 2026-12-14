"""Shared records: what clients chose to share (design doc v2, section 3.13).

Clients create and revoke shares from the app (shares/{uid_tid_type_ref},
Firestore rules check ownership and the item). Therapists read shared items
only through these endpoints, which return nothing that isn't covered by an
active share: revoked or deleted items disappear from every list and view.
Therapists see a client's display name only, never email or phone.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Response

from .. import appointments as ap
from .. import notebooks as nb
from .. import topics
from ..firebase import db, together
from ..security import Principal, verified_therapist

router = APIRouter(prefix="/clients", tags=["clients"])

SHARE_TYPES = ("journal", "insightCards", "trends")
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
# Statuses that mean the therapist accepted the client at least once.
BOOKED = (ap.CONFIRMED, ap.READY, ap.IN_PROGRESS, ap.COMPLETED, ap.NO_SHOW)


def share_id(uid: str, tid: str, item_type: str, item_ref: str = "all") -> str:
    return f"{uid}_{tid}_{item_type}_{item_ref}"


def _active_shares(tid: str, uid: str | None = None) -> list[dict]:
    q = db().collection("shares").where("therapistId", "==", tid)
    if uid:
        q = q.where("userId", "==", uid)
    out = []
    for s in q.stream():
        d = s.to_dict()
        if d.get("revokedAt") is None and d.get("itemType") in SHARE_TYPES:
            out.append({"id": s.id, **d})
    return out


def _journal(uid: str, jid: str) -> dict | None:
    snap = db().collection("users").document(uid).collection("journals").document(jid).get()
    return {"id": jid, **snap.to_dict()} if snap.exists else None


def _title(j: dict) -> str:
    t = (j.get("title") or "").strip()
    if t:
        return t
    first = " ".join((j.get("text") or "").split()[:6])
    return first + ("…" if len((j.get("text") or "").split()) > 6 else "") if first else "Untitled entry"


def _excerpt(text: str, n: int = 140) -> str:
    text = " ".join((text or "").split())
    return text if len(text) <= n else text[: n - 1].rsplit(" ", 1)[0] + "…"


# All that the list and the client page show: the rest isn't downloaded.
APPT_FIELDS = ["userId", "userDisplayName", "status", "confirmedAt", "start", "end", "rating", "sessionNumber"]


def _appointments(tid: str, uid: str | None = None) -> list:
    q = db().collection("appointments").where("therapistId", "==", tid)
    return list((q.where("userId", "==", uid) if uid else q).select(APPT_FIELDS).stream())


def _name(uid: str) -> str:
    u = db().collection("users").document(uid).get()
    return ((u.to_dict() or {}).get("displayName") if u.exists else None) or "Client"


def _relationship(appts: list, shares: list[dict]) -> dict:
    """Clients of this therapist: anyone they accepted at least once, plus
    anyone who shared something with them."""
    clients: dict[str, dict] = {}
    for s in appts:
        a = {"id": s.id, **s.to_dict()}
        accepted = a["status"] in BOOKED or (a["status"] == ap.CANCELLED and a.get("confirmedAt"))
        c = clients.setdefault(a["userId"], {"uid": a["userId"], "displayName": a.get("userDisplayName") or "Client",
                                             "appointments": [], "shares": [], "accepted": False})
        c["appointments"].append(a)
        c["accepted"] = c["accepted"] or bool(accepted)
    for sh in shares:
        c = clients.setdefault(sh["userId"], {"uid": sh["userId"], "displayName": None, "appointments": [],
                                              "shares": [], "accepted": False})
        c["shares"].append(sh)
    unnamed = [uid for uid, c in clients.items() if not c["displayName"]]
    for uid, name in zip(unnamed, together(_name, unnamed)):
        clients[uid]["displayName"] = name
    # the others only ever sent requests that weren't accepted
    return {uid: c for uid, c in clients.items() if c["accepted"] or c["shares"]}


def _summary(c: dict, now: datetime, tid: str) -> dict:
    appts = c["appointments"]
    done = [a for a in appts if a["status"] == ap.COMPLETED]
    upcoming = [a for a in appts if a["status"] in (ap.CONFIRMED, ap.READY, ap.IN_PROGRESS) and a["end"] > now]
    accepted = [a for a in appts if a["status"] in BOOKED]
    week_ago = now - timedelta(days=7)
    journals = [s for s in c["shares"] if s["itemType"] == "journal"]
    since = [a["start"] for a in accepted] + [s["sharedAt"] for s in c["shares"] if s.get("sharedAt")]
    ratings = [a["rating"] for a in appts if a.get("rating")]
    return {
        "uid": c["uid"],
        "displayName": c["displayName"],
        "sessions": len(done),
        "lastSession": max((a["start"] for a in done), default=None),
        "nextSession": min((a["start"] for a in upcoming), default=None),
        "clientSince": min(since, default=None),
        "shared": {
            "journals": len(journals),
            "newJournals": sum(1 for s in journals if (s.get("sharedAt") or EPOCH) >= week_ago),
            "insightCards": any(s["itemType"] == "insightCards" for s in c["shares"]),
            "trends": any(s["itemType"] == "trends" for s in c["shares"]),
        },
        "ratings": {"count": len(ratings), "average": round(sum(ratings) / len(ratings), 1) if ratings else None},
        "notebookId": nb.notebook_id(tid, c["uid"]),
    }


@router.get("")
def list_clients(p: Principal = Depends(verified_therapist)):
    """Client list (M14)."""
    now = ap.now()
    appts, shares, books = together(lambda read: read(), (
        lambda: _appointments(p.uid), lambda: _active_shares(p.uid),
        lambda: {s.id for s in db().collection("notebooks").where("therapistId", "==", p.uid).select(["clientId"]).stream()}))
    rows = [_summary(c, now, p.uid) for c in _relationship(appts, shares).values()]
    for r in rows:
        if r["notebookId"] not in books:
            r["notebookId"] = None
    rows.sort(key=lambda r: (r["nextSession"] is None, r["nextSession"] or EPOCH, (r["displayName"] or "").lower()))
    return {"clients": rows}


@router.get("/shares/recent")
def recent_shares(days: int = Query(7, ge=1, le=60), p: Principal = Depends(verified_therapist)):
    """Shares received recently, for the dashboard."""
    since = ap.now() - timedelta(days=days)
    recent = [sh for sh in _active_shares(p.uid) if (sh.get("sharedAt") or EPOCH) >= since]
    uids = sorted({sh["userId"] for sh in recent})
    reads = [lambda sh=sh: _journal(sh["userId"], sh["itemRef"]) if sh["itemType"] == "journal" else None for sh in recent]
    reads += [lambda uid=uid: _name(uid) for uid in uids]
    got = together(lambda read: read(), reads)
    entries, names = got[:len(recent)], dict(zip(uids, got[len(recent):]))
    out = []
    for sh, j in zip(recent, entries):
        item = {"clientUid": sh["userId"], "clientName": names.get(sh["userId"], "Client"), "itemType": sh["itemType"],
                "sharedAt": sh.get("sharedAt"), "title": None, "journalId": None}
        if sh["itemType"] == "journal":
            if not j:
                continue  # deleted entries disappear
            item.update({"title": _title(j), "journalId": j["id"]})
        out.append(item)
    out.sort(key=lambda r: r["sharedAt"] or EPOCH, reverse=True)
    return {"shares": out}


@router.get("/{uid}")
def client_detail(uid: str, p: Principal = Depends(verified_therapist)):
    """Client detail (M14): sessions, shared items, and the therapist's own
    pinned summary from the notebook."""
    nid = nb.notebook_id(p.uid, uid)
    appts, shares, nsnap = together(lambda read: read(), (
        lambda: _appointments(p.uid, uid), lambda: _active_shares(p.uid, uid), lambda: nb.nb_ref(nid).get()))
    c = _relationship(appts, shares).get(uid)
    if not c:
        raise HTTPException(404, "Client not found.")
    now = ap.now()
    info = _summary(c, now, p.uid)
    journals, full = [], {}
    shared = [sh for sh in c["shares"] if sh["itemType"] == "journal"]
    for sh, j in zip(shared, together(lambda sh: _journal(uid, sh["itemRef"]), shared)):
        if not j:
            continue
        journals.append({"id": j["id"], "title": _title(j), "excerpt": _excerpt(j.get("text")),
                         "createdAt": j.get("createdAt"), "editedAt": j.get("editedAt"), "sharedAt": sh.get("sharedAt")})
        full[j["id"]] = (j, sh)
    journals.sort(key=lambda x: x["createdAt"] or EPOCH, reverse=True)
    # The newest entries in full, already read above: the portal opens them without
    # another request (and still checks each one again when it is opened).
    entries = [_entry_out(*full[x["id"]]) for x in journals[:PRELOAD_ENTRIES]]
    sessions = sorted(
        [{"id": a["id"], "start": a["start"], "end": a["end"], "status": a["status"],
          "sessionNumber": a.get("sessionNumber"), "rating": a.get("rating")} for a in c["appointments"]
         if a["status"] in BOOKED or a["status"] == ap.CANCELLED],
        key=lambda x: x["start"], reverse=True)
    pinned = None
    if nsnap.exists:
        pinned = {"text": nb.open_(p.uid, nsnap.get("pinnedSummaryEnc"), nb.ctx_pinned(nid)),
                  "updatedAt": nsnap.to_dict().get("pinnedUpdatedAt")}
    return {
        **info,
        "notebookId": nid if nsnap.exists else None,
        "pinnedSummary": pinned,
        "journals": journals,
        "entries": entries,
        "categories": sorted({s["itemType"] for s in c["shares"] if s["itemType"] != "journal"}),
        "sessionsList": sessions,
    }


def _shared_entry(uid: str, jid: str, tid: str) -> dict:
    """The entry, if it is actively shared with this therapist (else 404)."""
    snap = db().collection("shares").document(share_id(uid, tid, "journal", jid)).get()
    sh = snap.to_dict() if snap.exists else None
    if not sh or sh.get("revokedAt") is not None or sh.get("therapistId") != tid or sh.get("userId") != uid:
        raise HTTPException(404, "This entry isn't shared with you.")
    j = _journal(uid, jid)
    if not j:
        raise HTTPException(404, "This entry isn't shared with you.")
    return {**j, "_share": sh}


# How many of the newest shared entries the client page sends in full.
PRELOAD_ENTRIES = 5


def _entry_out(j: dict, sh: dict) -> dict:
    """A shared entry as the portal shows it. 'body' is the formatted text (bold,
    colours, lists) when the client used any; 'photos' lists the entry's photos,
    each read through the photo endpoint below."""
    # Topics made from the current version only; emotions are never extracted.
    insights = topics.current_topics(j)
    photos = [{"id": x.get("id"), "w": x.get("w"), "h": x.get("h")}
              for x in (j.get("photos") or []) if isinstance(x, dict) and x.get("id")]
    return {"id": j["id"], "title": _title(j), "text": j.get("text") or "", "body": j.get("body") or None,
            "photos": photos, "createdAt": j.get("createdAt"),
            "editedAt": j.get("editedAt"), "sharedAt": sh.get("sharedAt"), "insights": insights}


@router.get("/{uid}/journals/{jid}")
def shared_journal(uid: str, jid: str, p: Principal = Depends(verified_therapist)):
    """One shared journal entry, read-only. Needs an active share for exactly
    this entry and this therapist."""
    j = _shared_entry(uid, jid, p.uid)
    return _entry_out({**j, "id": jid}, j["_share"])


@router.get("/{uid}/journals/{jid}/photos/{pid}")
def shared_journal_photo(uid: str, jid: str, pid: str, p: Principal = Depends(verified_therapist)):
    """One photo of a shared entry (JPEG), only while the entry is shared."""
    j = _shared_entry(uid, jid, p.uid)
    if not any(isinstance(x, dict) and x.get("id") == pid for x in (j.get("photos") or [])):
        raise HTTPException(404, "That photo isn't part of this entry.")
    snap = (db().collection("users").document(uid).collection("journals").document(jid)
            .collection("photos").document(pid).get())
    data = (snap.to_dict() or {}).get("data") if snap.exists else None
    if not isinstance(data, (bytes, bytearray)):
        raise HTTPException(404, "That photo isn't available yet.")
    return Response(bytes(data), media_type="image/jpeg", headers={"Cache-Control": "private, no-store"})
