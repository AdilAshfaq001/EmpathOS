"""Signed LiveKit webhooks: the trusted attendance record (design doc v2, 3.15).

In LiveKit Cloud > Settings > Webhooks, point a webhook at
https://<public backend URL>/webhooks/livekit (during development, a tunnel such
as `cloudflared tunnel --url http://localhost:8000`). Without it, attendance is
still kept right by polling LiveKit (ticker, presence and end endpoints).
"""
from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool

from .. import appointments as ap
from .. import video

router = APIRouter(prefix="/webhooks", tags=["webhooks"])


@router.post("/livekit")
async def livekit(request: Request):
    if not video.configured():
        raise HTTPException(503, "Video isn't set up on this server.")
    body = (await request.body()).decode("utf-8")
    try:
        event = video.receive_webhook(body, request.headers.get("Authorization", ""))
    except Exception:
        raise HTTPException(401, "Invalid webhook signature.")
    result = await run_in_threadpool(ap.handle_webhook, event)
    return {"ok": True, "handled": result}
