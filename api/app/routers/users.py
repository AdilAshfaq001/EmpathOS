"""App users (clients). Section 3.1: the backend sets the role claim."""
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from ..firebase import SERVER_TIMESTAMP, db, fb_auth
from ..security import Principal, signed_in

router = APIRouter(prefix="/users", tags=["users"])


class InitIn(BaseModel):
    displayName: str = Field(min_length=1, max_length=40)


@router.post("/me/init")
def init(body: InitIn, p: Principal = Depends(signed_in)):
    """Called once by the app after sign-up: role=user and the users/{uid} doc.
    The client must refresh its ID token afterwards to see the claim."""
    if p.role and p.role != "user":
        raise HTTPException(409, "This email is already used for a different kind of account.")
    if not p.role:
        fb_auth().set_custom_user_claims(p.uid, {"role": "user"})
    ref = db().collection("users").document(p.uid)
    if not ref.get().exists:
        ref.set({
            "displayName": body.displayName.strip(),
            "role": "user",
            "createdAt": SERVER_TIMESTAMP,
            "prefs": {"avatarEnabled": True, "voiceOutput": True, "cameraAnalysis": False},
        })
    return {"role": "user"}
