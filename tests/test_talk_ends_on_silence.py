"""A talk mode that ends on silence: the brain's VAD ends each utterance, transcribes only speech, and says so."""

import asyncio
import json
from types import SimpleNamespace

import pytest

from freefall.config import Config
from freefall.server.session import HEADER, Session

SPEECH = b"\x00\x20" * 2400  # 100 ms of loud PCM16 at 24 kHz
QUIET = b"\x00\x00" * 2400  # 100 ms of silence


def test_an_utterance_ends_after_its_silence_and_only_its_speech_is_heard(monkeypatch):
    async def run():
        heard, events = [], []

        async def transcribe(pcm, rate):
            heard.append(len(pcm))
            return ""

        async def send(raw):
            events.append(json.loads(raw)["type"])

        monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
        session = Session(Config(provider="fake", decider="fake", stt="fake"), ws=SimpleNamespace(send=send))
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        seq = 0
        for chunk in [QUIET] * 30 + [SPEECH] * 10 + [QUIET] * 5:
            seq += 1
            await session.receive(HEADER.pack(2, seq / 10, seq) + chunk)
        for _ in range(50):
            await asyncio.sleep(0)
        assert "input.audio.ended" in events
        assert len(heard) == 1
        # The 3 s of silence before the speech is never transcribed: the pre-roll and the speech are.
        assert heard[0] < len(QUIET) * 30
        assert not session.audio

    asyncio.run(run())


@pytest.mark.parametrize("bad", [0, 100, 20000, "800", 800.0, True])
def test_end_on_silence_must_be_whole_milliseconds_in_range(bad):
    async def run():
        session = Session(
            Config(provider="fake", decider="fake", stt="fake"), ws=SimpleNamespace(send=lambda raw: asyncio.sleep(0))
        )
        with pytest.raises(ValueError, match="end_on_silence_ms"):
            await session.create({"modes": ["dry-run"], "end_on_silence_ms": bad})

    asyncio.run(run())
