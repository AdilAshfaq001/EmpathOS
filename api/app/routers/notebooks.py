"""Therapist notebook API (design doc v2, sections 3.16 and 7.1).

Everything here decrypts or encrypts with the calling therapist's own data
key, and only for notebooks they own. Admins, clients and the AI never reach
these endpoints (verified therapists only; suspension blocks them at once).
"""
from __future__ import annotations

from datetime import datetime, timezone

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from pydantic import BaseModel, Field, field_validator

from .. import crypto
from .. import notebooks as nb
from ..appointments import now as nb_now
from ..firebase import ArrayUnion, Increment, SERVER_TIMESTAMP, db, together, transactional
from ..protect import DocId
from ..security import Principal, verified_therapist

router = APIRouter(prefix="/notebooks", tags=["notebooks"])

TAG_MAX = 12
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)


class Conflict(Exception):
    def __init__(self, msg):
        self.msg = msg


def _clean_tags(tags: list[str]) -> list[str]:
    out = []
    for t in tags:
        t = " ".join(t.strip().lower().split())[:30]
        if t and t not in out:
            out.append(t)
    if len(out) > TAG_MAX:
        raise ValueError(f"Use at most {TAG_MAX} tags.")
    return out


def _own(nid: str, p: Principal, snap=None) -> dict:
    snap = snap or nb.nb_ref(nid).get()
    if not snap.exists or snap.get("therapistId") != p.uid:
        raise HTTPException(404, "Notebook not found.")
    return snap.to_dict()


def _page(nid: str, pid: str) -> dict:
    snap = nb.page_ref(nid, pid).get()
    if not snap.exists:
        raise HTTPException(404, "Page not found.")
    return {"id": snap.id, **snap.to_dict()}


META = ("type", "title", "template", "tags", "status", "appointmentId", "sessionNumber", "sessionStart", "createdAt",
        "updatedAt", "finalizedAt", "edited", "rev", "addendaCount")


def _page_meta(d: dict) -> dict:
    return {k: d.get(k) for k in ("id", *META)}


def _pages(nid: str) -> list[dict]:
    # the list of pages, without the notes on them
    rows = [{"id": s.id, **s.to_dict()} for s in nb.nb_ref(nid).collection("pages").select(META).stream()]

    def key(d):  # session pages newest first, then free pages by title
        if d.get("type") == "session":
            return (0, -(d.get("sessionNumber") or 0), "")
        return (1, 0, (d.get("title") or "").lower())

    rows.sort(key=key)
    return rows


def _open_notebook(nid: str, p: Principal, *more) -> tuple:
    """The notebook, its pages and follow-ups (and `more` reads), all at once. Nothing is
    decrypted or returned unless the notebook is this therapist's."""
    snap, pages, rows, *rest = together(lambda read: read(), (
        lambda: nb.nb_ref(nid).get(), lambda: _pages(nid),
        lambda: list(nb.nb_ref(nid).collection("followUps").stream()), *more))
    return _own(nid, p, snap), pages, _followups(nid, p.uid, rows), *rest


def _followups(nid: str, tid: str, rows: list) -> list[dict]:
    out = []
    for s in rows:
        d = s.to_dict()
        out.append({"id": s.id, "text": nb.open_(tid, d.get("textEnc"), nb.ctx_followup(nid, s.id)),
                    "done": bool(d.get("done")), "sourcePageId": d.get("sourcePageId"),
                    "donePageId": d.get("donePageId"), "createdAt": d.get("createdAt"), "doneAt": d.get("doneAt")})
    out.sort(key=lambda f: (f["done"], f["createdAt"] or EPOCH))
    return out


def _touch(nid: str, tags: list[str] | None = None):
    upd = {"lastEditedAt": SERVER_TIMESTAMP}
    if tags:
        upd["tags"] = ArrayUnion(tags)
    nb.nb_ref(nid).update(upd)


# ----------------------------------------------------------------------------- lists
@router.get("")
def list_notebooks(p: Principal = Depends(verified_therapist)):
    """My notebooks (M19): one per client, with page and follow-up counts."""
    out = []
    books = list(db().collection("notebooks").where("therapistId", "==", p.uid).stream())
    got = together(lambda q: [x.to_dict() for x in q.stream()], [
        *(s.reference.collection("pages").select(["type", "edited"]) for s in books),
        *(s.reference.collection("followUps").where("done", "==", False).select(["done"]) for s in books)])
    for s, pages, fus in zip(books, got, got[len(books):]):
        d = s.to_dict()
        out.append({
            "id": s.id,
            "clientDisplayName": d.get("clientDisplayName"),
            "pageCount": len(pages),
            "sessionPages": sum(1 for x in pages if x.get("type") == "session"),
            "editedPages": sum(1 for x in pages if x.get("edited")),
            "openFollowUps": len(fus),
            "tags": sorted(set(d.get("tags") or [])),
            "createdAt": d.get("createdAt"),
            "lastEditedAt": d.get("lastEditedAt"),
            "lastOpenedAt": d.get("lastOpenedAt"),
        })
    out.sort(key=lambda r: (r["lastEditedAt"] or r["createdAt"] or EPOCH), reverse=True)
    return {"notebooks": out}


@router.get("/search-text")
def search_text(p: Principal = Depends(verified_therapist)):
    """Decrypted plain text of every page, for search in the browser
    (section 3.16: no server-side text index is kept)."""
    out = []
    books = list(db().collection("notebooks").where("therapistId", "==", p.uid).stream())
    for s, pages in zip(books, together(lambda s: list(s.reference.collection("pages").stream()), books)):
        d = s.to_dict()
        summary = nb.open_(p.uid, d.get("pinnedSummaryEnc"), nb.ctx_pinned(s.id))
        if summary:
            out.append({"notebookId": s.id, "pageId": None, "title": "Pinned summary", "text": summary, "tags": []})
        for pg in pages:
            pd = pg.to_dict()
            html = nb.open_(p.uid, pd.get("contentEnc"), nb.ctx_page(s.id, pg.id))
            out.append({"notebookId": s.id, "pageId": pg.id, "title": pd.get("title"), "tags": pd.get("tags") or [],
                        "text": nb.html_to_text(html), "updatedAt": pd.get("updatedAt")})
    return {"entries": out}


@router.get("/{nid}")
def get_notebook(nid: str, later: BackgroundTasks, p: Principal = Depends(verified_therapist)):
    d, pages, followups = _open_notebook(nid, p)
    later.add_task(nb.nb_ref(nid).update, {"lastOpenedAt": SERVER_TIMESTAMP})  # the page doesn't wait for this
    return {
        "id": nid,
        "clientId": d.get("clientId"),
        "clientDisplayName": d.get("clientDisplayName"),
        "pinnedSummary": nb.open_(p.uid, d.get("pinnedSummaryEnc"), nb.ctx_pinned(nid)),
        "pinnedUpdatedAt": d.get("pinnedUpdatedAt"),
        "tags": sorted(set(d.get("tags") or [])),
        "createdAt": d.get("createdAt"),
        "pages": [_page_meta(x) for x in pages],
        "followUps": followups,
    }


# ----------------------------------------------------------------------------- pages
@router.get("/{nid}/pages/{pid}")
def get_page(nid: str, pid: str, p: Principal = Depends(verified_therapist)):
    _, rows, followups, snap, added = _open_notebook(
        nid, p, lambda: nb.page_ref(nid, pid).get(), lambda: list(nb.page_ref(nid, pid).collection("addenda").stream()))
    if not snap.exists:
        raise HTTPException(404, "Page not found.")
    d, pages = {"id": pid, **snap.to_dict()}, {x["id"]: x for x in rows}
    addenda = []
    for s in added:
        a = s.to_dict()
        addenda.append({"id": s.id, "text": nb.open_(p.uid, a.get("textEnc"), nb.ctx_addendum(nid, pid, s.id)),
                        "createdAt": a.get("createdAt")})
    addenda.sort(key=lambda x: x["createdAt"] or EPOCH)
    fus = nb.followups_for_page(pages, followups, pid)
    return {
        **_page_meta(d),
        "content": nb.open_(p.uid, d.get("contentEnc"), nb.ctx_page(nid, pid)),
        "addenda": addenda,
        "followUps": fus,
    }


class PageIn(BaseModel):
    content: str = Field("", max_length=nb.MAX_CONTENT)
    title: str | None = Field(None, max_length=80)
    tags: list[str] | None = None
    template: str | None = Field(None, max_length=60)
    rev: int | None = None

    @field_validator("tags")
    @classmethod
    def _tags(cls, v):
        return None if v is None else _clean_tags(v)


@router.put("/{nid}/pages/{pid}")
def save_page(nid: str, pid: str, body: PageIn, p: Principal = Depends(verified_therapist)):
    """Autosave target: encrypts and stores the page. Finalized pages are locked."""
    _own(nid, p)
    ref = nb.page_ref(nid, pid)
    sealed = nb.seal(p.uid, body.content, nb.ctx_page(nid, pid))

    @transactional
    def run(tx):
        snap = ref.get(transaction=tx)
        if not snap.exists:
            raise Conflict("Page not found.")
        cur = snap.to_dict()
        if cur.get("status") == "finalized":
            raise Conflict("This page is finalized. Add an addendum to correct it.")
        if body.rev is not None and body.rev != cur.get("rev", 0):
            raise Conflict("This page was changed in another window. Reload it to see the latest version.")
        upd = {"contentEnc": sealed, "keyVersion": crypto.KEY_VERSION, "edited": True, "rev": cur.get("rev", 0) + 1,
               "updatedAt": SERVER_TIMESTAMP}
        if body.tags is not None:
            upd["tags"] = body.tags
        if body.template is not None:
            upd["template"] = body.template
        if body.title is not None:
            if cur.get("type") != "free":
                raise Conflict("Session page titles are set automatically.")
            title = body.title.strip()
            if not title:
                raise Conflict("Give the page a title.")
            upd["title"] = title
        # Free pages keep their history: the previous text becomes a saved version
        # (at most one per 10 minutes, so autosave doesn't flood it).
        last = cur.get("lastVersionAt")
        if cur.get("type") == "free" and cur.get("edited") and (last is None or nb_now() - last >= nb.VERSION_EVERY):
            vref = ref.collection("versions").document()
            old = nb.open_(p.uid, cur.get("contentEnc"), nb.ctx_page(nid, pid))
            tx.set(vref, {"contentEnc": nb.seal(p.uid, old, nb.ctx_version(nb.ctx_page(nid, pid), vref.id)),
                          "title": cur.get("title"), "savedAt": cur.get("updatedAt") or nb_now()})
            upd["lastVersionAt"] = nb_now()
        tx.update(ref, upd)
        return upd["rev"]

    try:
        rev = run(db().transaction())
    except Conflict as c:
        raise HTTPException(409 if "not found" not in c.msg else 404, c.msg)
    _touch(nid, body.tags)
    return {"rev": rev, "savedAt": nb_now()}


class NewPageIn(BaseModel):
    title: str = Field(min_length=1, max_length=80)
    template: str | None = Field(None, max_length=60)
    tags: list[str] = []
    content: str = Field("", max_length=nb.MAX_CONTENT)

    @field_validator("tags")
    @classmethod
    def _tags(cls, v):
        return _clean_tags(v)


@router.post("/{nid}/pages", status_code=201)
def new_page(nid: str, body: NewPageIn, p: Principal = Depends(verified_therapist)):
    """Free pages: Background, Treatment plan, Things to follow up, and so on."""
    _own(nid, p)
    ref = nb.nb_ref(nid).collection("pages").document()
    ref.set({
        "type": "free",
        "appointmentId": None,
        "sessionNumber": None,
        "title": body.title.strip(),
        "template": body.template,
        "tags": body.tags,
        "contentEnc": nb.seal(p.uid, body.content, nb.ctx_page(nid, ref.id)),
        "keyVersion": crypto.KEY_VERSION,
        "status": "draft",
        "edited": bool(body.content),
        "rev": 0,
        "createdAt": SERVER_TIMESTAMP,
        "updatedAt": SERVER_TIMESTAMP,
    })
    _touch(nid, body.tags)
    return {"id": ref.id}


@router.post("/{nid}/pages/{pid}/finalize")
def finalize(nid: str, pid: str, p: Principal = Depends(verified_therapist)):
    """Locks a session page; corrections become dated addenda."""
    _own(nid, p)
    ref = nb.page_ref(nid, pid)

    @transactional
    def run(tx):
        snap = ref.get(transaction=tx)
        if not snap.exists:
            raise Conflict("Page not found.")
        cur = snap.to_dict()
        if cur.get("type") != "session":
            raise Conflict("Only session pages are finalized. Other pages stay editable.")
        if cur.get("status") == "finalized":
            raise Conflict("This page is already finalized.")
        start = cur.get("sessionStart")
        if start and start > nb_now():
            raise Conflict("You can finalize a session page once the session has started.")
        tx.update(ref, {"status": "finalized", "finalizedAt": SERVER_TIMESTAMP, "updatedAt": SERVER_TIMESTAMP})

    try:
        run(db().transaction())
    except Conflict as c:
        raise HTTPException(409 if "not found" not in c.msg else 404, c.msg)
    _touch(nid)
    return {"status": "finalized"}


class AddendumIn(BaseModel):
    text: str = Field(min_length=1, max_length=4000)


@router.post("/{nid}/pages/{pid}/addenda", status_code=201)
def add_addendum(nid: str, pid: str, body: AddendumIn, p: Principal = Depends(verified_therapist)):
    _own(nid, p)
    d = _page(nid, pid)
    if d.get("status") != "finalized":
        raise HTTPException(409, "Addenda are for finalized pages. Edit the page directly instead.")
    ref = nb.page_ref(nid, pid).collection("addenda").document()
    ref.set({"textEnc": nb.seal(p.uid, body.text.strip(), nb.ctx_addendum(nid, pid, ref.id)),
             "createdAt": SERVER_TIMESTAMP})
    nb.page_ref(nid, pid).update({"addendaCount": Increment(1)})
    _touch(nid)
    return {"id": ref.id, "createdAt": nb_now()}


@router.get("/{nid}/pages/{pid}/versions")
def list_versions(nid: str, pid: str, p: Principal = Depends(verified_therapist)):
    _own(nid, p)
    _page(nid, pid)
    rows = []
    for s in nb.page_ref(nid, pid).collection("versions").stream():
        d = s.to_dict()
        rows.append({"id": s.id, "title": d.get("title"), "savedAt": d.get("savedAt")})
    rows.sort(key=lambda r: r["savedAt"] or EPOCH, reverse=True)
    return {"versions": rows}


@router.get("/{nid}/pages/{pid}/versions/{vid}")
def get_version(nid: str, pid: str, vid: str, p: Principal = Depends(verified_therapist)):
    _own(nid, p)
    snap = nb.page_ref(nid, pid).collection("versions").document(vid).get()
    if not snap.exists:
        raise HTTPException(404, "Version not found.")
    d = snap.to_dict()
    return {"id": vid, "title": d.get("title"), "savedAt": d.get("savedAt"),
            "content": nb.open_(p.uid, d.get("contentEnc"), nb.ctx_version(nb.ctx_page(nid, pid), vid))}


# ----------------------------------------------------------------------------- pinned summary
class SummaryIn(BaseModel):
    text: str = Field("", max_length=2000)


@router.put("/{nid}/summary")
def save_summary(nid: str, body: SummaryIn, p: Principal = Depends(verified_therapist)):
    """The pinned summary is written only by the therapist (never generated)."""
    d = _own(nid, p)
    ref = nb.nb_ref(nid)
    last = d.get("pinnedVersionAt")
    old = nb.open_(p.uid, d.get("pinnedSummaryEnc"), nb.ctx_pinned(nid))
    if old and old != body.text and (last is None or nb_now() - last >= nb.VERSION_EVERY):
        vref = ref.collection("summaryVersions").document()
        vref.set({"textEnc": nb.seal(p.uid, old, nb.ctx_version(nb.ctx_pinned(nid), vref.id)),
                  "savedAt": d.get("pinnedUpdatedAt") or nb_now()})
        ref.update({"pinnedVersionAt": nb_now()})
    ref.update({"pinnedSummaryEnc": nb.seal(p.uid, body.text.strip(), nb.ctx_pinned(nid)),
                "pinnedUpdatedAt": SERVER_TIMESTAMP, "lastEditedAt": SERVER_TIMESTAMP})
    return {"savedAt": nb_now()}


@router.get("/{nid}/summary/versions")
def summary_versions(nid: str, p: Principal = Depends(verified_therapist)):
    """Earlier versions of the pinned summary, newest first."""
    _own(nid, p)
    rows = []
    for s in nb.nb_ref(nid).collection("summaryVersions").stream():
        d = s.to_dict()
        rows.append({"id": s.id, "savedAt": d.get("savedAt"),
                     "text": nb.open_(p.uid, d.get("textEnc"), nb.ctx_version(nb.ctx_pinned(nid), s.id))})
    rows.sort(key=lambda r: r["savedAt"] or EPOCH, reverse=True)
    return {"versions": rows}


# ----------------------------------------------------------------------------- follow-ups
class FollowUpIn(BaseModel):
    text: str = Field(min_length=1, max_length=200)
    pageId: DocId | None = None


@router.post("/{nid}/followups", status_code=201)
def add_followup(nid: str, body: FollowUpIn, p: Principal = Depends(verified_therapist)):
    """Follow-ups are written by the therapist; the system only carries open
    ones forward to the next session page."""
    _own(nid, p)
    if body.pageId:
        _page(nid, body.pageId)
    ref = nb.nb_ref(nid).collection("followUps").document()
    ref.set({"textEnc": nb.seal(p.uid, body.text.strip(), nb.ctx_followup(nid, ref.id)), "done": False,
             "sourcePageId": body.pageId, "donePageId": None, "createdAt": SERVER_TIMESTAMP, "doneAt": None})
    _touch(nid)
    return {"id": ref.id}


class FollowUpPatch(BaseModel):
    done: bool | None = None
    text: str | None = Field(None, min_length=1, max_length=200)
    pageId: DocId | None = None  # the page it was ticked on


@router.patch("/{nid}/followups/{fid}")
def update_followup(nid: str, fid: str, body: FollowUpPatch, p: Principal = Depends(verified_therapist)):
    _own(nid, p)
    ref = nb.nb_ref(nid).collection("followUps").document(fid)
    if not ref.get().exists:
        raise HTTPException(404, "Follow-up not found.")
    upd = {}
    if body.text is not None:
        upd["textEnc"] = nb.seal(p.uid, body.text.strip(), nb.ctx_followup(nid, fid))
    if body.done is not None:
        upd.update({"done": body.done, "doneAt": SERVER_TIMESTAMP if body.done else None,
                    "donePageId": body.pageId if body.done else None})
    if upd:
        ref.update(upd)
        _touch(nid)
    return {"ok": True}


@router.delete("/{nid}/followups/{fid}")
def delete_followup(nid: str, fid: str, p: Principal = Depends(verified_therapist)):
    _own(nid, p)
    ref = nb.nb_ref(nid).collection("followUps").document(fid)
    if not ref.get().exists:
        raise HTTPException(404, "Follow-up not found.")
    ref.delete()
    _touch(nid)
    return {"ok": True}
