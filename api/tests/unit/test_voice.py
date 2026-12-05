"""Journal voice entries (Journal spec; FR7.2–7.4): the backend relays the app's
microphone audio to Deepgram and sends the words back. These tests use a fake
Deepgram; nothing here reaches the real service."""
import asyncio
import json
import time

import pytest
from starlette.websockets import WebSocketDisconnect

from app.config import get_settings
from app.routers import voice


def result(text, final=False):
    return json.dumps({"type": "Results", "is_final": final, "speech_final": final,
                       "channel": {"alternatives": [{"transcript": text, "confidence": 0.9}]}})


class FakeDeepgram:
    """Answers each audio frame with the next scripted message; Finalize sends the
    `on_finalize` message, CloseStream ends the stream (as Deepgram does)."""

    def __init__(self, replies=(), on_finalize=None, fail=None):
        self.replies = list(replies)
        self.on_finalize = on_finalize
        self.fail = fail
        self.sent = []
        self.keys = []
        self.closed = False
        self.q = None

    async def __call__(self, key):
        self.keys.append(key)
        if self.fail:
            raise self.fail
        self.q = asyncio.Queue()
        return self

    async def send(self, m):
        self.sent.append(m)
        if isinstance(m, bytes):
            if self.replies:
                await self.q.put(self.replies.pop(0))
            return
        kind = json.loads(m)["type"]
        if kind == "Finalize" and self.on_finalize:
            await self.q.put(self.on_finalize)
        if kind == "CloseStream":
            await self.q.put(None)

    def __aiter__(self):
        return self

    async def __anext__(self):
        m = await self.q.get()
        if m is None:
            raise StopAsyncIteration
        return m

    async def close(self):
        self.closed = True

    def control(self):
        return [json.loads(m)["type"] for m in self.sent if isinstance(m, str)]

    def audio(self):
        return [m for m in self.sent if isinstance(m, bytes)]


@pytest.fixture
def dg():
    fake = FakeDeepgram()
    voice.set_backend(fake)
    return fake


def refused(world, headers):
    with pytest.raises(WebSocketDisconnect) as e:
        with world.api.websocket_connect("/journals/listen", headers=headers):
            pass
    return e.value.code


def test_refuses_without_a_signed_in_client(world, dg):
    assert refused(world, {}) == voice.CLOSE_UNAUTHORIZED
    assert refused(world, {"Authorization": "Bearer nonsense"}) == voice.CLOSE_UNAUTHORIZED
    _, ttok = world.therapist()
    assert refused(world, world.h(ttok)) == voice.CLOSE_FORBIDDEN
    assert dg.keys == []  # Deepgram is never contacted for them


def test_unavailable_without_a_key_or_when_deepgram_fails(world, dg, monkeypatch):
    _, tok = world.client()
    monkeypatch.setattr(get_settings(), "deepgram_api_key", "")
    assert refused(world, world.h(tok)) == voice.CLOSE_UNAVAILABLE
    assert dg.keys == []
    monkeypatch.setattr(get_settings(), "deepgram_api_key", "dg-unit-test-key")
    dg.fail = OSError("no route")
    assert refused(world, world.h(tok)) == voice.CLOSE_UNAVAILABLE


def test_relays_audio_and_words_then_finishes(world, dg):
    _, tok = world.client()
    dg.replies = [result("i thought"), result("I thought it went okay.", final=True), json.dumps({"type": "Metadata"})]
    dg.on_finalize = result("Then I slept.", final=True)
    frames = [bytes([i]) * 3200 for i in range(3)]
    seen = []
    with world.api.websocket_connect("/journals/listen", headers=world.h(tok)) as ws:
        ws.send_bytes(frames[0])
        seen.append(ws.receive_json())
        ws.send_bytes(frames[1])
        seen.append(ws.receive_json())
        ws.send_bytes(frames[2])  # answered with Metadata: not passed on
        ws.send_text(json.dumps({"type": "Finalize"}))
        seen.append(ws.receive_json())
        ws.send_text(json.dumps({"type": "CloseStream"}))
        seen.append(ws.receive_json())
        with pytest.raises(WebSocketDisconnect):
            ws.receive_json()
    assert seen == [{"partial": "i thought"}, {"final": "I thought it went okay."},
                    {"final": "Then I slept."}, {"done": True}]
    assert dg.audio() == frames  # unchanged, in order
    assert dg.control() == ["Finalize", "CloseStream"]
    assert dg.keys == ["dg-unit-test-key"] and dg.closed
    assert all("dg-unit-test-key" not in json.dumps(m) for m in seen)


def test_only_known_control_messages_pass(world, dg):
    _, tok = world.client()
    with world.api.websocket_connect("/journals/listen", headers=world.h(tok)) as ws:
        ws.send_text("not json")
        ws.send_text(json.dumps({"type": "Configure", "model": "other"}))
        ws.send_text(json.dumps({"type": "CloseStream", "extra": "dropped"}))
        assert ws.receive_json() == {"done": True}
    assert dg.sent == [json.dumps({"type": "CloseStream"})]


def test_keeps_deepgram_open_while_paused(world, dg, monkeypatch):
    monkeypatch.setattr(voice, "IDLE_KEEPALIVE_SECONDS", 0.2)
    _, tok = world.client()
    with world.api.websocket_connect("/journals/listen", headers=world.h(tok)) as ws:
        ws.send_bytes(b"\0" * 320)
        time.sleep(0.7)  # paused: no audio
        ws.send_text(json.dumps({"type": "CloseStream"}))
        assert ws.receive_json() == {"done": True}
    assert "KeepAlive" in dg.control()


def test_leaving_closes_deepgram(world, dg):
    _, tok = world.client()
    with world.api.websocket_connect("/journals/listen", headers=world.h(tok)) as ws:
        ws.send_bytes(b"\0" * 320)
    deadline = time.monotonic() + 2
    while not dg.closed and time.monotonic() < deadline:
        time.sleep(0.02)
    assert dg.closed


def test_oversized_frames_end_the_session(world, dg):
    _, tok = world.client()
    with world.api.websocket_connect("/journals/listen", headers=world.h(tok)) as ws:
        ws.send_bytes(b"\0" * (voice.MAX_FRAME_BYTES + 1))
        with pytest.raises(WebSocketDisconnect):
            ws.receive_json()
    assert dg.audio() == []
