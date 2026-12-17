"""A hands-free microphone never takes this Mac's own spoken reply for the person."""

import asyncio
import json
from types import SimpleNamespace

from freefall.config import Config
from freefall.server.session import HEADER, Session

SPEECH = b"\x00\x20" * 2400  # 100 ms of loud PCM16 at 24 kHz
QUIET = b"\x00\x00" * 2400


def test_audio_heard_while_the_brain_speaks_is_dropped(monkeypatch):
    async def run():
        heard = []

        async def transcribe(pcm, rate):
            heard.append(len(pcm))
            return ""

        async def send(raw):
            json.loads(raw)

        monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
        session = Session(
            Config(provider="fake", decider="fake", stt="fake", speak="voice-local"), ws=SimpleNamespace(send=send)
        )
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        seq = 0

        async def feed(chunks):
            nonlocal seq
            for chunk in chunks:
                seq += 1
                await session.receive(HEADER.pack(2, seq / 10, seq) + chunk)
            for _ in range(20):
                await asyncio.sleep(0)

        monkeypatch.setattr(type(session.speaker), "speaking", property(lambda self: True))
        await feed([SPEECH] * 10 + [QUIET] * 5)
        assert heard == []  # its own voice: nothing transcribed
        monkeypatch.setattr(type(session.speaker), "speaking", property(lambda self: False))
        await feed([SPEECH] * 10 + [QUIET] * 5)
        assert len(heard) == 1  # the person, once it is quiet again

    asyncio.run(run())
