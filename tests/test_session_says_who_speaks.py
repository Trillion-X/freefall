"""session.created says whether the brain speaks say lines, and in which voices, so the app never speaks them a
second time and offers those voices for each agent."""

import asyncio
import json
from types import SimpleNamespace

import pytest

from freefall.config import Config
from freefall.server.session import Session

CLIVE = [{"id": "record:voice:clive", "label": "Clive", "default": True}]


@pytest.mark.parametrize(
    "speak,server,created",
    [
        ("voice-local", CLIVE, {"speaks": True, "voices": CLIVE}),
        ("voice-local", None, {"speaks": False}),
        ("", CLIVE, {"speaks": False}),
    ],
)
def test_speaks_and_its_voices_only_when_a_voice_server_answers(monkeypatch, speak, server, created):
    async def run():
        events = []

        async def send(raw):
            events.append(json.loads(raw))

        async def voices(self, timeout_s=1.0):
            return server

        monkeypatch.setattr("freefall.audio.speak.Speaker.voices", voices)
        session = Session(
            Config(provider="fake", decider="fake", stt="fake", speak=speak), ws=SimpleNamespace(send=send)
        )
        await session.create({"modes": ["dry-run"]})
        data = next(e for e in events if e["type"] == "session.created")["data"]
        assert {k: data[k] for k in created} == created
        assert ("voices" in data) is ("voices" in created)

    asyncio.run(run())
