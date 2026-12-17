"""`say` lines are spoken on this Mac in the acting client's voice, in every mode (audio/speak.py).

conftest records what would be spoken in speak.SAID instead of reaching a voice server."""

import asyncio

from freefall.audio import speak
from freefall.audio.speak import Speaker
from freefall.config import load_config
from test_server import client, until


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
            for line, voice in (('say "first"', "record:voice:lewis"), ('say "second"', None)):
                assert await s.call("act", lines=[line], voice=voice) == [f"{line} (ok)"]
                assert (await until(ws, "say"))["text"] in line  # the app still shows the line
            await asyncio.sleep(0)  # the speaker's tasks run
            assert ("first", "record:voice:lewis") in speak.SAID
            assert ("second", s.speaker.voice) in speak.SAID
            await s.stop()
            assert ("<stop>", "") in speak.SAID

    asyncio.run(run())


def test_voices_set_keeps_each_voice_on_its_actor_row():
    async def run():
        async with client("dry-run") as (ws, s):
            await s.set_voices({"Freefall": "record:voice:lewis-fable", "Claude": "record:voice:daniel"})
            assert s.agent_voice("Claude") == "record:voice:daniel"
            assert s.agent_voice("Freefall") == "record:voice:lewis-fable"
            await s.set_voices({"Claude": "record:voice:clive"})  # one actor's row; the other keeps its voice
            assert s.agent_voice("Claude") == "record:voice:clive"
            assert s.agent_voice("Freefall") == "record:voice:lewis-fable"
            await s.set_voices({"Claude": None})
            assert s.agent_voice("Claude") is None
            for bad in (None, {}, {"": "x"}, {"a": 3}, {"a": ""}, {str(i): "v" for i in range(65)}):
                try:
                    await s.set_voices(bad)
                except ValueError:
                    continue
                raise AssertionError(f"accepted {bad!r}")

    asyncio.run(run())


def test_the_app_set_voice_wins_for_that_agents_mcp_calls():
    from freefall.server.hearing import Hearing

    hearing = Hearing()
    hearing.touch("mcp_1", name="Claude")
    hearing.voices.update({"Claude": "record:voice:lewis"})  # what Hub.set_actors reads from the rows
    assert hearing.voice_for("mcp_1") == "record:voice:lewis"
    assert hearing.voice_for("mcp_2") is None and hearing.voice_for(None) is None


def test_a_say_only_act_needs_no_frame_or_screen_recording():
    """Speaking acts on nothing on the screen: with no frame at all, a say batch is spoken; any other line still needs one."""
    from freefall.server.session import Session

    async def run():
        s = Session(load_config())  # local: no client, no frame, nothing captured
        assert s.ring.newest() is None
        out = await s.call("act", lines=['say "no frame needed"'], voice="record:voice:clive")
        assert out == ['say "no frame needed" (ok)']
        await asyncio.sleep(0)
        assert ("no frame needed", "record:voice:clive") in speak.SAID
        assert s.capture is None  # nothing started capturing the screen

    asyncio.run(run())


def test_a_batch_with_any_other_line_is_not_said_without_a_frame():
    from freefall.server.session import said_only

    assert said_only(['say "a"', 'say "b"']) is not None
    for lines in ([], ['say "a"', "click 1 2"], ["wait 1"], None, ['say "a\nb"']):
        assert said_only(lines) is None


def test_the_apps_voices_set_reaches_a_say_from_the_named_mcp_client():
    """The whole wire: the app sends voices.set on its WebSocket, the brain keeps it on
    the "Claude" actor row and reads the rows back, an MCP client named "Claude"
    (freefall_listen name) sends act over the control socket, and its say is spoken
    in that row's voice; another client keeps its own."""
    from test_server import send
    from test_task_ids_across_sessions import app_session, control, hub
    from ws_test_server import socket_dir

    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "a") as (ws, s):
                await send(ws, "voices.set", agents={"Claude": "record:voice:clive-ming"})
                h.hearing.touch("mcp_claude", name="Claude")
                for _ in range(100):  # the brain reads voices.set off the socket
                    if s.agent_voice("Claude"):
                        break
                    await asyncio.sleep(0.01)
                said = await control(h, op="act", client="mcp_claude", lines=['say "named"'], voice=None)
                assert said == {"value": ['say "named" (ok)']}
                other = await control(
                    h, op="act", client="mcp_other", lines=['say "unnamed"'], voice="record:voice:lewis"
                )
                assert other == {"value": ['say "unnamed" (ok)']}
                await asyncio.sleep(0)
                assert ("named", "record:voice:clive-ming") in speak.SAID
                assert ("unnamed", "record:voice:lewis") in speak.SAID

    asyncio.run(run())
