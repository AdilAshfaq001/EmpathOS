"""Protection that covers every route: request limits, a size limit, security
headers and the format of ids. Each attack and its test: tests/unit/test_security.py.

The counters live in this process's memory, which is enough because exactly one
backend runs (see main.py). They start again when the backend does.
"""
from __future__ import annotations

import re
import threading
import time
from typing import Annotated

from fastapi import HTTPException
from pydantic import StringConstraints
from starlette.datastructures import Headers, MutableHeaders
from starlette.requests import HTTPConnection
from starlette.responses import JSONResponse

from .config import get_settings

# ---------------------------------------------------------------- ids (NoSQL injection)
# An id becomes part of a Firestore path. Without this check, "a/private/account" would
# point at a different document than the one the code means.
_ID = r"^[A-Za-z0-9_-]{1,200}$"
DocId = Annotated[str, StringConstraints(pattern=_ID)]
_ID_RE = re.compile(r"[A-Za-z0-9_-]{1,200}")


def safe_ids(conn: HTTPConnection) -> None:
    """Every id in a URL must look like one of ours; anything else doesn't exist."""
    if not all(_ID_RE.fullmatch(str(v)) for v in conn.path_params.values()):
        raise HTTPException(404, "Not found.")


# ---------------------------------------------------------------- request limits (flooding, guessing)
# path -> (requests, seconds) for one address. Everything also counts towards the overall limit.
TIGHT = {
    "/therapists/register": (10, 3600),
    "/users/me/init": (20, 3600),
    "/auth/mfa/verify": (20, 60),
    "/auth/mfa/enable": (20, 60),
    "/auth/mfa/backup-codes": (20, 60),
}

_seen: dict[tuple[str, str], tuple[float, int]] = {}  # (address, what) -> (window ends, requests)
_lock = threading.Lock()
_clock = time.monotonic  # tests move it


def reset() -> None:
    with _lock:
        _seen.clear()


def _wait(address: str, what: str, most: int, seconds: int) -> int:
    """Count one request. 0 if it's allowed, or the seconds until it would be."""
    now = _clock()
    with _lock:
        if len(_seen) > 20_000:
            for k in [k for k, (ends, _) in _seen.items() if ends <= now]:
                del _seen[k]
        ends, n = _seen.get((address, what), (0.0, 0))
        if ends <= now:
            ends, n = now + seconds, 0
        _seen[(address, what)] = (ends, n + 1)
    return 0 if n < most else max(1, int(ends - now) + 1)


def _limited(scope) -> int:
    s = get_settings()
    if not s.rate_limits:
        return 0
    # Behind the tunnel, uvicorn has already put the visitor's own address here.
    address = (scope.get("client") or ("unknown",))[0]
    wait = _wait(address, "all", s.requests_per_minute, 60)
    path = scope["path"].rstrip("/")
    if path in TIGHT:
        wait = max(wait, _wait(address, path, *TIGHT[path]))
    return wait


# ---------------------------------------------------------------- headers
HEADERS = {
    "X-Content-Type-Options": "nosniff",  # a file is only ever what its type says
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
}
API_CSP = "default-src 'none'; frame-ancestors 'none'"  # the API only returns data and files

TOO_LARGE = "That request is too large."


class Protect:
    """Pure ASGI, so it also covers WebSockets and sees the body as it arrives."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] not in ("http", "websocket"):
            return await self.app(scope, receive, send)
        wait = _limited(scope)
        if scope["type"] == "websocket":
            if wait:
                await receive()
                return await send({"type": "websocket.close", "code": 4429})
            return await self.app(scope, receive, send)

        async def out(message):
            if message["type"] == "http.response.start":
                h = MutableHeaders(scope=message)
                for k, v in HEADERS.items():
                    h[k] = v
                if not get_settings().api_docs:  # the docs page needs its own scripts
                    h["Content-Security-Policy"] = API_CSP
            await send(message)

        if wait:
            return await JSONResponse({"detail": "Too many requests. Please wait a moment and try again."}, 429,
                                      headers={"Retry-After": str(wait)})(scope, receive, out)
        most = get_settings().max_request_bytes
        try:
            said = int(Headers(scope=scope).get("content-length") or 0)
        except ValueError:
            said = 0
        if said > most:
            return await JSONResponse({"detail": TOO_LARGE}, 413)(scope, receive, out)

        got = 0

        async def counted():  # a chunked body doesn't say its size first
            nonlocal got
            message = await receive()
            got += len(message.get("body") or b"")
            if got > most:
                raise HTTPException(413, TOO_LARGE)
            return message

        await self.app(scope, counted, out)
