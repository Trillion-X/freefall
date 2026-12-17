"""session.created says whether the brain speaks say lines, so the app never speaks them a second time."""

import asyncio
import json
from types import SimpleNamespace

import pytest

from freefall.config import Config
from freefall.server.session import Session


@pytest.mark.parametrize("speak,answers,speaks", [("voice-local", True, True), ("voice-local", False, False), ("", True, False)])
def test_speaks_only_when_a_voice_server_answers(monkeypatch, speak, answers, speaks):
    async def run():
        events = []

        async def send(raw):
            events.append(json.loads(raw))

        async def answer(self, timeout_s=1.0):
            return answers

        monkeypatch.setattr("freefall.audio.speak.Speaker.answers", answer)
        session = Session(Config(provider="fake", decider="fake", stt="fake", speak=speak), ws=SimpleNamespace(send=send))
        await session.create({"modes": ["dry-run"]})
        created = next(e for e in events if e["type"] == "session.created")
        assert created["data"]["speaks"] is speaks

    asyncio.run(run())
