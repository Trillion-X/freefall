"""`say` lines are spoken on this Mac in the acting client's voice, in every mode (audio/speak.py).

conftest records what would be spoken in speak.SAID instead of reaching a voice server."""

import asyncio

from freefall.audio import speak
from freefall.audio.speak import Speaker
from freefall.config import load_config
from test_server import client


def test_speaker_is_off_without_a_server_and_refuses_one_off_this_mac(monkeypatch):
    cfg = load_config(overrides={"speak": ""})
    assert Speaker.from_config(cfg) is None
    monkeypatch.setenv("FREEFALL_VOICE_LOCAL_BASE_URL", "http://example.com:8179/v1")
    assert Speaker.from_config(load_config()) is None
    monkeypatch.setenv("FREEFALL_VOICE_LOCAL_BASE_URL", "http://127.0.0.1:8179/v1")
    speaker = Speaker.from_config(load_config(overrides={"voice": "record:voice:clive"}))
    assert speaker.base_url == "http://127.0.0.1:8179/v1" and speaker.voice == "record:voice:clive"


def test_an_mcp_say_is_spoken_in_dry_run_in_the_clients_voice():
    async def run():
        async with client("dry-run") as (ws, s):
            assert s.mode == "dry-run"
            await s.call("act", lines=['say "first"'], voice="record:voice:lewis")
            await s.call("act", lines=['say "second"'])
            await asyncio.sleep(0)  # the speaker's tasks run
            await asyncio.sleep(0)
            assert ("first", "record:voice:lewis") in speak.SAID
            assert ("second", s.speaker.voice) in speak.SAID
            await s.stop()
            assert ("<stop>", "") in speak.SAID

    asyncio.run(run())
