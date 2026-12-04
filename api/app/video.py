"""LiveKit video rooms (design doc v2, section 3.15).

One room per online appointment, named `appt-<appointmentId>`, for at most two
people. The LiveKit secret never leaves the backend: clients get a short-lived
token that can only join that one room, and only after the join checks pass.

Attendance comes from LiveKit itself, never from the clients: signed webhooks
(participant joined/left, room finished) when the backend is reachable from the
internet, and a poll of the room's participant list (the ticker, End session and
the presence endpoint) so attendance stays right without a public URL.
"""
from __future__ import annotations

import asyncio
import json
from datetime import timedelta

from livekit import api as lk

from .config import get_settings

ROOM_PREFIX = "appt-"
TOKEN_TTL = timedelta(minutes=15)  # only needed to connect; LiveKit refreshes it while connected
EMPTY_TIMEOUT_S = 30 * 60  # an empty room closes after 30 minutes (never an active call)
SIDES = ("user", "therapist")


class VideoUnavailable(Exception):
    """LiveKit isn't configured or can't be reached."""


def configured() -> bool:
    s = get_settings()
    return bool(s.livekit_url and s.livekit_api_key and s.livekit_api_secret)


def server_url() -> str:
    return get_settings().livekit_url


def room_name(aid: str) -> str:
    return f"{ROOM_PREFIX}{aid}"


def aid_from_room(room: str) -> str | None:
    return room[len(ROOM_PREFIX):] if room and room.startswith(ROOM_PREFIX) else None


def identity(side: str, uid: str) -> str:
    return f"{side}-{uid}"


def parse_identity(ident: str) -> tuple[str | None, str | None]:
    side, _, uid = (ident or "").partition("-")
    return (side, uid) if side in SIDES and uid else (None, None)


def join_token(aid: str, side: str, uid: str, name: str) -> str:
    """A token that can join only this appointment's room, as this person."""
    s = get_settings()
    grants = lk.VideoGrants(room_join=True, room=room_name(aid), can_publish=True, can_subscribe=True,
                            can_publish_data=True, can_update_own_metadata=False)
    return (
        lk.AccessToken(s.livekit_api_key, s.livekit_api_secret)
        .with_identity(identity(side, uid))
        .with_name(name or side.title())
        .with_metadata(json.dumps({"side": side}))
        .with_grants(grants)
        .with_ttl(TOKEN_TTL)
        .to_jwt()
    )


def receive_webhook(body: str, auth_header: str):
    """Verify LiveKit's signature over the body; returns a WebhookEvent."""
    s = get_settings()
    token = auth_header[7:] if auth_header.lower().startswith("bearer ") else auth_header
    receiver = lk.WebhookReceiver(lk.TokenVerifier(s.livekit_api_key, s.livekit_api_secret))
    return receiver.receive(body, token)


# ----------------------------------------------------------------------------- room service
class LiveKitBackend:
    """Talks to the LiveKit server API (async SDK driven from sync code)."""

    def _call(self, fn):
        if not configured():
            raise VideoUnavailable("Video isn't set up on this server.")
        s = get_settings()

        async def go():
            async with lk.LiveKitAPI(s.livekit_url, s.livekit_api_key, s.livekit_api_secret) as client:
                return await fn(client)

        try:
            return asyncio.run(go())
        except lk.TwirpError:
            raise
        except Exception as e:  # network, DNS, timeouts
            raise VideoUnavailable("Can't reach the video service right now. Please try again.") from e

    def create_room(self, name: str) -> None:
        self._call(lambda c: c.room.create_room(
            lk.CreateRoomRequest(name=name, max_participants=2, empty_timeout=EMPTY_TIMEOUT_S,
                                 departure_timeout=EMPTY_TIMEOUT_S)))

    def delete_room(self, name: str) -> bool:
        try:
            self._call(lambda c: c.room.delete_room(lk.DeleteRoomRequest(room=name)))
            return True
        except lk.TwirpError as e:
            if e.code == "not_found":
                return False
            raise

    def remove_participant(self, name: str, ident: str) -> None:
        try:
            self._call(lambda c: c.room.remove_participant(lk.RoomParticipantIdentity(room=name, identity=ident)))
        except lk.TwirpError as e:
            if e.code != "not_found":
                raise

    def participants(self, name: str) -> list[str] | None:
        """Identities currently in the room, or None if the room doesn't exist."""
        async def fn(c):
            rooms = await c.room.list_rooms(lk.ListRoomsRequest(names=[name]))
            if not rooms.rooms:
                return None
            res = await c.room.list_participants(lk.ListParticipantsRequest(room=name))
            return [p.identity for p in res.participants if p.state != lk.ParticipantInfo.State.DISCONNECTED]

        try:
            return self._call(fn)
        except lk.TwirpError as e:
            if e.code == "not_found":
                return None
            raise


_backend = LiveKitBackend()


def set_backend(backend) -> None:
    """Tests swap in a fake room service."""
    global _backend
    _backend = backend if backend is not None else LiveKitBackend()


def ensure_room(aid: str) -> None:
    _backend.create_room(room_name(aid))


def close_room(aid: str) -> bool:
    return _backend.delete_room(room_name(aid))


def remove_participant(aid: str, ident: str) -> None:
    """Takes someone out of the room. LiveKit Cloud stores max_participants but
    doesn't always enforce it, so the backend keeps the room to its two people."""
    _backend.remove_participant(room_name(aid), ident)


def present_identities(aid: str) -> set[str] | None:
    """Identities in the room right now (None: the room doesn't exist)."""
    idents = _backend.participants(room_name(aid))
    return None if idents is None else set(idents)
