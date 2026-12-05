"""Journal entries (design doc v2, section 3.9). Clients write their entries
straight to Firestore (the rules check them, and offline saves upload later);
the backend only adds topics."""
import base64
import binascii
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from .. import topics
from ..security import Principal, app_user

router = APIRouter(prefix="/journals", tags=["journals"])


@router.post("/{jid}/analyze")
def analyze(jid: str, p: Principal = Depends(app_user)):
    """Find topics for one of the caller's own entries, if it's waiting for them.
    The app calls this once the entry reaches Firestore; the sweep covers the rest."""
    try:
        return topics.analyze(p.uid, jid)
    except topics.EntryNotFound:
        raise HTTPException(404, "That entry couldn't be found.")


MAX_PHOTO_BYTES = 1_200_000


class PromptsIn(BaseModel):
    title: str = Field("", max_length=120)
    text: str = Field("", max_length=20000)
    photos: list[str] = Field(default_factory=list, max_length=topics.MAX_PHOTOS)


@router.post("/prompts")
def prompts(body: PromptsIn, p: Principal = Depends(app_user)):
    """Generate prompt (Journal spec): 2 or 3 questions about the entry being
    written, from its title, text and photos. The entry isn't stored here."""
    if not topics.consented(p.uid) or not topics.consented_prompts(p.uid):
        raise HTTPException(403, "Accept the writing prompts notice first.")
    photos = []
    for b in body.photos:
        try:
            raw = base64.b64decode(b, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(422, "A photo couldn't be read.")
        if len(raw) > MAX_PHOTO_BYTES:
            raise HTTPException(413, "A photo is too large.")
        photos.append(raw)
    try:
        return {"prompts": topics.prompts(body.title, body.text, photos)}
    except topics.TopicsBusy:
        raise HTTPException(503, "Prompts aren't available right now. Try again in a moment.")


class WeekIn(BaseModel):
    start: datetime
    end: datetime


@router.post("/insights/helped")
def helped(body: WeekIn, p: Principal = Depends(app_user)):
    """"Something that seemed to help" for one week (Journal spec, Insights)."""
    if body.start.tzinfo is None or body.end.tzinfo is None:
        raise HTTPException(422, "Give times with a time zone.")
    if not timedelta(days=6) <= body.end - body.start <= timedelta(days=8):
        raise HTTPException(422, "Ask for one week.")
    if not topics.consented(p.uid):
        return {"note": None, "entryIds": []}
    return topics.helped(p.uid, body.start, body.end)
