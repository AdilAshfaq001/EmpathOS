"""Helpers for live scripts and system tests (real Firebase project and LiveKit).

* Sign in the way the apps do (Identity Toolkit REST with the public web key).
* Read and write Firestore through its REST API *as a signed-in person*, so the
  security rules apply exactly as they do for the Android app and the portal.
* Join a LiveKit room as a real participant with synthetic camera and
  microphone tracks (livekit rtc SDK), the way a phone or browser would.

Nothing here holds a secret: the LiveKit secret is read from api/.env by the
backend code only when minting a token, as the API itself does.
"""
from __future__ import annotations

import asyncio
import threading
from datetime import datetime

import httpx

from app.firebase import fb_auth

WEB_API_KEY = "AIzaSyD9TX32riLAvqjtQjXrP6cNR0oHK80_VHE"  # public web config (therapist-portal/src/firebase.js)
PROJECT = "empathos-b9b6e"
IDT = "https://identitytoolkit.googleapis.com/v1/accounts"
DOCS = f"projects/{PROJECT}/databases/(default)/documents"
FS = f"https://firestore.googleapis.com/v1/{DOCS}"

http = httpx.Client(timeout=30)  # one connection pool: each new TLS connection costs seconds


# ----------------------------------------------------------------------------- sign-in
def h(tok: str) -> dict:
    return {"Authorization": f"Bearer {tok}"}


def pw_signin(email: str, pw: str) -> str:
    r = http.post(f"{IDT}:signInWithPassword?key={WEB_API_KEY}",
                  json={"email": email, "password": pw, "returnSecureToken": True})
    r.raise_for_status()
    return r.json()["idToken"]


def custom_signin(token: str | bytes) -> str:
    token = token.decode() if isinstance(token, bytes) else token
    r = http.post(f"{IDT}:signInWithCustomToken?key={WEB_API_KEY}", json={"token": token, "returnSecureToken": True})
    r.raise_for_status()
    return r.json()["idToken"]


def id_token(uid: str) -> str:
    """An ID token for this account (custom token sign-in, carries its claims)."""
    return custom_signin(fb_auth().create_custom_token(uid))


# ----------------------------------------------------------------------------- Firestore REST
def value(v) -> dict:
    """Python value -> Firestore REST Value."""
    if v is None:
        return {"nullValue": "NULL_VALUE"}
    if isinstance(v, bool):
        return {"booleanValue": v}
    if isinstance(v, int):
        return {"integerValue": str(v)}
    if isinstance(v, float):
        return {"doubleValue": v}
    if isinstance(v, str):
        return {"stringValue": v}
    if isinstance(v, datetime):
        return {"timestampValue": v.isoformat().replace("+00:00", "Z")}
    if isinstance(v, (list, tuple)):
        return {"arrayValue": {"values": [value(x) for x in v]}}
    if isinstance(v, dict):
        return {"mapValue": {"fields": {k: value(x) for k, x in v.items()}}}
    raise TypeError(f"can't encode {type(v)}")


def unvalue(v: dict):
    """Firestore REST Value -> Python value (enough for assertions)."""
    (kind, x), = v.items()
    if kind == "mapValue":
        return {k: unvalue(y) for k, y in (x.get("fields") or {}).items()}
    if kind == "arrayValue":
        return [unvalue(y) for y in x.get("values") or []]
    if kind == "integerValue":
        return int(x)
    if kind == "nullValue":
        return None
    return x


class Rest:
    """Firestore as one signed-in person (security rules apply)."""

    def __init__(self, tok: str | None):
        self.tok = tok

    @property
    def headers(self):
        return h(self.tok) if self.tok else {}

    def get(self, path: str) -> httpx.Response:
        return http.get(f"{FS}/{path}", headers=self.headers)

    def fields(self, path: str) -> dict:
        r = self.get(path)
        r.raise_for_status()
        return unvalue({"mapValue": {"fields": r.json().get("fields") or {}}})

    def commit(self, *writes: dict) -> httpx.Response:
        return http.post(f"{FS}:commit", headers=self.headers, json={"writes": list(writes)})

    @staticmethod
    def write(path: str, data: dict | None = None, *, server_time=(), mask=None, exists=None) -> dict:
        """One write for commit(): set/merge `data`, server timestamps for the
        `server_time` fields (request.time in the rules), optional precondition."""
        w: dict = {"update": {"name": f"{DOCS}/{path}", "fields": {k: value(v) for k, v in (data or {}).items()}}}
        if mask is not None:
            w["updateMask"] = {"fieldPaths": list(mask)}
        if server_time:
            w["updateTransforms"] = [{"fieldPath": f, "setToServerValue": "REQUEST_TIME"} for f in server_time]
        if exists is not None:
            w["currentDocument"] = {"exists": exists}
        return w

    def create(self, path: str, data: dict, server_time=()) -> httpx.Response:
        return self.commit(self.write(path, data, server_time=server_time, exists=False))

    def update(self, path: str, data: dict, server_time=()) -> httpx.Response:
        """Changes only the given fields (plus server timestamps)."""
        return self.commit(self.write(path, data, server_time=server_time, mask=list(data), exists=True))

    def delete(self, path: str) -> httpx.Response:
        return http.delete(f"{FS}/{path}", headers=self.headers)


# ----------------------------------------------------------------------------- consent-based sharing
def share_id(uid: str, tid: str, item_type: str, item_ref: str = "all") -> str:
    return f"{uid}_{tid}_{item_type}_{item_ref}"


def share(rest: Rest, uid: str, tid: str, item_type: str, item_ref: str = "all") -> httpx.Response:
    """Share an item with a therapist, as the Android app does."""
    return rest.create(f"shares/{share_id(uid, tid, item_type, item_ref)}",
                       {"userId": uid, "therapistId": tid, "itemType": item_type, "itemRef": item_ref,
                        "revokedAt": None},
                       server_time=["sharedAt"])


def revoke(rest: Rest, uid: str, tid: str, item_type: str, item_ref: str = "all") -> httpx.Response:
    return rest.commit(Rest.write(f"shares/{share_id(uid, tid, item_type, item_ref)}", {}, mask=[],
                                  server_time=["revokedAt"], exists=True))


def reshare(rest: Rest, uid: str, tid: str, item_type: str, item_ref: str = "all") -> httpx.Response:
    return rest.commit(Rest.write(f"shares/{share_id(uid, tid, item_type, item_ref)}", {"revokedAt": None},
                                  mask=["revokedAt"], server_time=["sharedAt"], exists=True))


# ----------------------------------------------------------------------------- LiveKit participant
class Peer:
    """A real LiveKit participant with synthetic camera + microphone, running
    on its own event loop thread so tests and scripts can stay synchronous."""

    def __init__(self, label: str = "peer"):
        self.label = label
        self.loop = asyncio.new_event_loop()
        self.thread = threading.Thread(target=self.loop.run_forever, name=f"lk-{label}", daemon=True)
        self.thread.start()
        self.room = None
        self.disconnected = threading.Event()
        self.disconnect_reason = None
        self._pump = None

    def _run(self, coro, timeout: float = 30):
        return asyncio.run_coroutine_threadsafe(coro, self.loop).result(timeout)

    def connect(self, url: str, token: str, *, tracks: bool = True, timeout: float = 30) -> None:
        from livekit import rtc

        async def go():
            room = rtc.Room()

            @room.on("disconnected")
            def _gone(reason=None):
                self.disconnect_reason = reason
                self.disconnected.set()

            await room.connect(url, token)
            self.room = room
            if tracks:
                audio = rtc.AudioSource(48000, 1)
                video = rtc.VideoSource(160, 120)
                await room.local_participant.publish_track(
                    rtc.LocalAudioTrack.create_audio_track("microphone", audio),
                    rtc.TrackPublishOptions(source=rtc.TrackSource.SOURCE_MICROPHONE))
                await room.local_participant.publish_track(
                    rtc.LocalVideoTrack.create_video_track("camera", video),
                    rtc.TrackPublishOptions(source=rtc.TrackSource.SOURCE_CAMERA))
                self._pump = asyncio.ensure_future(self._frames(audio, video))

        self.disconnected.clear()
        self._run(go(), timeout)

    async def _frames(self, audio, video):
        """Keep sending silence and a grey picture, like a muted phone camera."""
        from livekit import rtc

        silence = rtc.AudioFrame.create(48000, 1, 480)
        grey = rtc.VideoFrame(160, 120, rtc.VideoBufferType.RGBA, bytes([90, 90, 90, 255]) * (160 * 120))
        try:
            while True:
                await audio.capture_frame(silence)
                video.capture_frame(grey)
                await asyncio.sleep(0.05)
        except asyncio.CancelledError:
            pass
        except Exception:  # source closed when the room ends
            pass

    def remote(self) -> dict[str, set[str]]:
        """Remote identities -> the track sources they publish ('camera', 'microphone')."""
        from livekit import rtc

        async def go():
            if not self.room:
                return {}
            out = {}
            for p in self.room.remote_participants.values():
                out[p.identity] = {rtc.TrackSource.Name(pub.source).removeprefix("SOURCE_").lower()
                                   for pub in p.track_publications.values()}
            return out

        return self._run(go())

    def wait_for(self, pred, timeout: float = 20, every: float = 0.25) -> bool:
        import time
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if pred():
                return True
            time.sleep(every)
        return pred()

    def disconnect(self) -> None:
        async def go():
            if self._pump:
                self._pump.cancel()
            if self.room:
                await self.room.disconnect()

        try:
            self._run(go(), 15)
        except Exception:
            pass

    def close(self) -> None:
        self.disconnect()
        self.loop.call_soon_threadsafe(self.loop.stop)
        self.thread.join(5)
