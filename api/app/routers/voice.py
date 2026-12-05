"""Journal voice entries: live speech to text (Journal spec; FR7.2–7.4).

The app streams microphone audio (16 kHz, 16-bit mono PCM) over a WebSocket while
the client talks. The backend relays it to Deepgram's live API (Nova-3, English)
and sends back the words as they are heard. The Deepgram key stays here; the app
never sees it or Deepgram's address. Nothing is stored and no words are logged.

From the app:  binary audio frames, and the text frames {"type": "KeepAlive"},
               {"type": "Finalize"} and {"type": "CloseStream"} (end of speech).
To the app:    {"partial": "..."} words still being spoken (they may change),
               {"final": "..."}   a finished stretch, punctuated,
               {"done": true}     after CloseStream, once everything is sent.
Refused before the socket opens: 4401 not signed in, 4403 not a client,
4503 voice unavailable (no key, or Deepgram can't be reached).
"""
from __future__ import annotations

import asyncio
import json
import logging
import time
from urllib.parse import urlencode

import anyio

from fastapi import APIRouter, HTTPException, WebSocket
from starlette.websockets import WebSocketState

from ..config import get_settings
from ..security import bearer_principal

log = logging.getLogger("empathos.voice")

router = APIRouter(tags=["journals"])

DEEPGRAM_URL = "wss://api.deepgram.com/v1/listen"
DEEPGRAM_PARAMS = {
    "model": "nova-3",
    "language": "en",
    "encoding": "linear16",
    "sample_rate": 16000,
    "channels": 1,
    "interim_results": "true",
    "smart_format": "true",
    "punctuate": "true",
    "endpointing": 300,
    "utterance_end_ms": 1000,
    "mip_opt_out": "true",  # the audio is not used to train Deepgram's models
}
CONTROL = {"KeepAlive", "Finalize", "CloseStream"}
MAX_FRAME_BYTES = 64 * 1024
SESSION_SECONDS = 11 * 60  # the app stops at 10 minutes; this is a backstop
IDLE_KEEPALIVE_SECONDS = 5.0  # Deepgram closes after about 10 s without audio (a pause)

CLOSE_UNAUTHORIZED = 4401
CLOSE_FORBIDDEN = 4403
CLOSE_UNAVAILABLE = 4503


async def _deepgram(key: str):
    from websockets.asyncio.client import connect

    return await connect(
        f"{DEEPGRAM_URL}?{urlencode(DEEPGRAM_PARAMS)}",
        additional_headers={"Authorization": f"Token {key}"},
        open_timeout=8,
        max_size=2**20,
    )


_connect = _deepgram


def set_backend(connect) -> None:
    """Unit tests replace the Deepgram connection (None restores the real one)."""
    global _connect
    _connect = connect or _deepgram


def _words(message: dict) -> str:
    alts = (message.get("channel") or {}).get("alternatives") or []
    return ((alts[0].get("transcript") if alts else "") or "").strip()


@router.websocket("/journals/listen")
async def listen(ws: WebSocket):
    try:
        p = bearer_principal(ws.headers.get("authorization", ""))
    except HTTPException:
        await ws.close(code=CLOSE_UNAUTHORIZED)
        return
    if p.role != "user":
        await ws.close(code=CLOSE_FORBIDDEN)
        return
    key = get_settings().deepgram_api_key
    if not key:
        log.warning("voice entry asked for, but DEEPGRAM_API_KEY isn't set")
        await ws.close(code=CLOSE_UNAVAILABLE)
        return
    try:
        upstream = await _connect(key)
    except Exception as e:  # noqa: BLE001 - any failure means "unavailable"
        log.warning("couldn't reach Deepgram: %s", type(e).__name__)
        await ws.close(code=CLOSE_UNAVAILABLE)
        return

    await ws.accept()
    started = time.monotonic()
    last_sent = time.monotonic()

    async def from_app():
        nonlocal last_sent
        while True:
            msg = await ws.receive()
            if msg["type"] == "websocket.disconnect":
                return
            data = msg.get("bytes")
            if data is not None:
                if len(data) > MAX_FRAME_BYTES:
                    return
                await upstream.send(data)
                last_sent = time.monotonic()
                continue
            try:
                kind = json.loads(msg.get("text") or "").get("type")
            except (ValueError, AttributeError):
                continue
            if kind in CONTROL:
                await upstream.send(json.dumps({"type": kind}))
                last_sent = time.monotonic()

    async def to_app():
        async for raw in upstream:
            if not isinstance(raw, str):
                continue
            try:
                m = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(m, dict) or m.get("type") != "Results":
                continue
            await ws.send_json({"final" if m.get("is_final") else "partial": _words(m)})
        await ws.send_json({"done": True})

    async def keep_alive():
        nonlocal last_sent
        while True:
            await asyncio.sleep(min(1.0, IDLE_KEEPALIVE_SECONDS / 2))
            if time.monotonic() - last_sent >= IDLE_KEEPALIVE_SECONDS:
                await upstream.send(json.dumps({"type": "KeepAlive"}))
                last_sent = time.monotonic()

    tasks = [asyncio.create_task(t()) for t in (from_app, to_app, keep_alive)]
    try:
        done, _ = await asyncio.wait(tasks, timeout=SESSION_SECONDS, return_when=asyncio.FIRST_COMPLETED)
        for t in done:
            if not t.cancelled() and t.exception() is not None:
                log.info("voice session ended: %s", type(t.exception()).__name__)
    finally:
        # Shielded: if the server cancels this handler, Deepgram is still closed.
        with anyio.CancelScope(shield=True):
            for t in tasks:
                t.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            try:
                await upstream.close()
            except Exception:  # noqa: BLE001
                pass
            if ws.client_state == WebSocketState.CONNECTED:
                try:
                    await ws.close(code=1000)
                except Exception:  # noqa: BLE001
                    pass
        log.info("voice session closed after %.0f s", time.monotonic() - started)
