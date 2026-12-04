"""Journal entries (design doc v2, section 3.9). Clients write their entries
straight to Firestore (the rules check them, and offline saves upload later);
the backend only adds topics."""
from fastapi import APIRouter, Depends, HTTPException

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
