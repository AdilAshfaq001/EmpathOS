"""Therapist notebook: storage and encryption (design doc v2, section 3.16).

One notebook per therapist and client: notebooks/{therapistId_clientId}.
Pages, addenda, follow-ups, the pinned summary and saved versions are encrypted
with the therapist's own data key (AES-GCM, bound to the document path), so
Firestore only ever holds ciphertext. Tags, titles, numbers and dates stay plain
so lists and filters work. Only the owning therapist can open a notebook, and
only through the backend (Firestore rules deny all client access).
"""
from __future__ import annotations

import re
from datetime import datetime, timedelta
from html.parser import HTMLParser
from zoneinfo import ZoneInfo

from . import crypto
from .firebase import SERVER_TIMESTAMP, db
from .keys import get_data_key

TZ = ZoneInfo("Asia/Karachi")
MAX_CONTENT = 200_000  # characters of editor HTML per page
VERSION_EVERY = timedelta(minutes=10)  # autosave keeps at most one old version per 10 minutes


def notebook_id(tid: str, uid: str) -> str:
    return f"{tid}_{uid}"


def nb_ref(nid: str):
    return db().collection("notebooks").document(nid)


def page_ref(nid: str, pid: str):
    return nb_ref(nid).collection("pages").document(pid)


# ----------------------------------------------------------------------------- encryption
def ctx_page(nid, pid):
    return f"notebook:{nid}:page:{pid}"


def ctx_pinned(nid):
    return f"notebook:{nid}:pinned"


def ctx_addendum(nid, pid, add_id):
    return f"notebook:{nid}:page:{pid}:addendum:{add_id}"


def ctx_followup(nid, fid):
    return f"notebook:{nid}:followup:{fid}"


def ctx_version(base_ctx, vid):
    return f"{base_ctx}:version:{vid}"


def seal(tid: str, text: str, context: str) -> bytes:
    return crypto.encrypt_text(get_data_key(tid), text or "", context)


def open_(tid: str, blob, context: str) -> str:
    if not blob:
        return ""
    return crypto.decrypt_text(get_data_key(tid), bytes(blob), context)


# ----------------------------------------------------------------------------- text helpers
class _Text(HTMLParser):
    BLOCKS = {"p", "h1", "h2", "h3", "h4", "li", "br", "div", "blockquote", "pre", "tr"}

    def __init__(self):
        super().__init__()
        self.out = []

    def handle_starttag(self, tag, attrs):
        if tag in self.BLOCKS:
            self.out.append("\n")

    def handle_data(self, data):
        self.out.append(data)


def html_to_text(html: str) -> str:
    p = _Text()
    p.feed(html or "")
    return re.sub(r"\n{2,}", "\n", "".join(p.out)).strip()


def session_title(n: int, start: datetime) -> str:
    d = start.astimezone(TZ)
    return f"Session {n} · {d.day} {d:%b %Y}"


# ----------------------------------------------------------------------------- notebook + session pages
def ensure_notebook(tid: str, uid: str, client_name: str) -> str:
    nid = notebook_id(tid, uid)
    ref = nb_ref(nid)
    if not ref.get().exists:
        ref.set({
            "therapistId": tid,
            "clientId": uid,
            "clientDisplayName": client_name or "Client",
            "pinnedSummaryEnc": seal(tid, "", ctx_pinned(nid)),
            "keyVersion": crypto.KEY_VERSION,
            "tags": [],
            "createdAt": SERVER_TIMESTAMP,
            "lastOpenedAt": None,
            "lastEditedAt": None,
        })
    return nid


def ensure_session_page(aid: str, a: dict) -> tuple[str, int]:
    """Called when a session is booked, which is when it is paid (section 7.2). Creates the
    client's notebook on the first one, and this appointment's session page
    (page id == appointment id, so it's idempotent). Returns (nid, number)."""
    tid = a["therapistId"]
    nid = ensure_notebook(tid, a["userId"], a.get("userDisplayName", ""))
    pref = page_ref(nid, aid)
    if not pref.get().exists:
        pref.set({
            "type": "session",
            "appointmentId": aid,
            "sessionStart": a["start"],
            "sessionNumber": 0,
            "title": "",
            "template": "SOAP",
            "tags": [],
            "contentEnc": seal(tid, "", ctx_page(nid, aid)),
            "keyVersion": crypto.KEY_VERSION,
            "status": "draft",
            "edited": False,
            "rev": 0,
            "createdAt": SERVER_TIMESTAMP,
            "updatedAt": SERVER_TIMESTAMP,
        })
    numbers = renumber_sessions(nid)
    return nid, numbers.get(aid, 1)


def _has_followups(nid: str, pid: str) -> bool:
    q = nb_ref(nid).collection("followUps").where("sourcePageId", "==", pid).limit(1)
    return any(True for _ in q.stream())


def drop_unused_session_page(aid: str, a: dict) -> bool:
    """A booked session was cancelled: remove its page if the therapist never
    wrote on it."""
    nid = notebook_id(a["therapistId"], a["userId"])
    pref = page_ref(nid, aid)
    snap = pref.get()
    if not snap.exists or snap.get("edited") or snap.get("status") == "finalized" or _has_followups(nid, aid):
        return False
    pref.delete()
    renumber_sessions(nid)
    return True


def move_session_page(aid: str, a: dict, start) -> None:
    """The session moved to another time: its page moves with it."""
    nid = notebook_id(a["therapistId"], a["userId"])
    pref = page_ref(nid, aid)
    if pref.get().exists:
        pref.update({"sessionStart": start})
        renumber_sessions(nid)


def renumber_sessions(nid: str) -> dict:
    """Session pages are numbered by appointment time, so accepting requests
    out of order (or a cancellation) never leaves the numbers out of order."""
    pages = [s for s in nb_ref(nid).collection("pages").where("type", "==", "session").stream()]
    rows = []
    for s in pages:
        d = s.to_dict()
        start = d.get("sessionStart")
        if start is None:  # pages made before sessionStart was stored
            appt = db().collection("appointments").document(d.get("appointmentId") or s.id).get()
            start = appt.get("start") if appt.exists else d.get("createdAt")
        rows.append((start, s))
    rows.sort(key=lambda r: (r[0] is None, r[0]))
    out = {}
    for n, (start, s) in enumerate(rows, 1):
        d = s.to_dict()
        out[s.id] = n
        upd = {}
        if d.get("sessionNumber") != n:
            upd["sessionNumber"] = n
        title = session_title(n, start) if start else f"Session {n}"
        if d.get("status") != "finalized" and d.get("title") != title:
            upd["title"] = title
        if upd:
            s.reference.update(upd)
            aref = db().collection("appointments").document(d.get("appointmentId") or s.id)
            if aref.get().exists:
                aref.update({"sessionNumber": n})
    return out


# ----------------------------------------------------------------------------- follow-ups
def followups_for_page(pages: dict, followups: list[dict], pid: str) -> dict:
    """Which follow-ups show on a session page (section 3.16):
    * added on this page;
    * still open and added on an earlier session page or a free page (carried over);
    * ticked on this page.
    `pages` maps page id -> page meta (needs type and sessionNumber)."""
    page = pages.get(pid) or {}
    n = page.get("sessionNumber") or 0
    added, carried = [], []
    for f in followups:
        src = pages.get(f.get("sourcePageId")) or {}
        if f.get("sourcePageId") == pid:
            added.append(f)
            continue
        earlier = src.get("type") == "free" or (src.get("type") == "session" and (src.get("sessionNumber") or 0) < n)
        if page.get("type") == "session" and earlier and (not f.get("done") or f.get("donePageId") == pid):
            carried.append(f)
    return {"added": added, "carried": carried}
