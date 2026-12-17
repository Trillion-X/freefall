"""What the user says with push to talk reaches the agent they talk to.

Each MCP client calls `freefall_listen` under the name it goes by. A final
transcript goes to the client the user names, else to the most recently
active client; with no listener it goes to the planner as before.
"""

import asyncio
import json
from types import SimpleNamespace

import pytest
from mcp.shared.memory import create_connected_server_and_client_session
from test_server import client, until
from test_task_ids_across_sessions import _Writer, app_session, control, hub
from ws_test_server import socket_dir

from freefall.mcp import Bridge, build
from freefall.server import NOT_RUNNING, Hub
from freefall.server.hearing import Hearing, name_pattern
from freefall.server.session import HEADER


async def held_open(hub, **req):
    """A control request whose caller keeps its end open while it waits,
    as the MCP bridge does (control() hangs up right after sending)."""
    reader = asyncio.StreamReader()
    reader.feed_data(json.dumps(req).encode() + b"\n")
    w = _Writer()
    await hub.control(reader, w)
    return json.loads(w.out)


class Clock:
    def __init__(self):
        self.t = 100.0

    def __call__(self):
        return self.t


def listening(h, clock, client, name=None):
    """`client` called listen once (and stopped waiting)."""
    x = h.touch(client, name=name)
    x.listens = True
    clock.t += 1
    return x


def test_nobody_listening_goes_to_the_planner():
    assert Hearing().deliver("open the calendar") is None


def test_the_named_agent_hears_it_else_the_most_recent():
    clock = Clock()
    h = Hearing(clock=clock)
    listening(h, clock, "a", "freefall-voices")
    listening(h, clock, "b", "Codex")
    assert h.deliver("freefall voices, run the build")["to"] == "freefall-voices"
    assert h.deliver("FreefallVoices again")["addressed"] == "freefall-voices"
    assert h.deliver("codex run the tests")["to"] == "Codex"
    assert h.deliver("Codex and freefall-voices both")["to"] == "Codex"  # the first name said
    # "codexes" is not the name Codex.
    unnamed = h.deliver("open the codexes folder")
    assert unnamed["to"] == "Codex" and unnamed["addressed"] is None
    # Unnamed: the conversation (the agent the last line went to) keeps it, whoever called last.
    h.touch("a")
    assert h.deliver("what time is it")["to"] == "Codex"
    clock.t += 181  # the conversation is over: the agent that called last takes it
    h.touch("a")
    assert h.deliver("what time is it now")["to"] == "freefall-voices"
    assert [u["text"] for u in h.listeners["b"].heard] == [
        "codex run the tests",
        "Codex and freefall-voices both",
        "open the codexes folder",
        "what time is it",
    ]


def test_a_client_that_never_listened_or_went_quiet_hears_nothing():
    clock = Clock()
    h = Hearing(clock=clock, ttl_s=60)
    h.touch("observer")  # called observe, never listen
    assert h.deliver("hello") is None
    listening(h, clock, "chat")
    clock.t += 61
    assert h.deliver("hello") is None
    h.sweep()
    assert "chat" not in h.listeners


@pytest.mark.parametrize(
    "name, said, hit",
    [
        ("claude-2", "Claude 2 look at this", True),
        ("claude-2", "claude 22", False),
        ("Ada", "adapt this", False),
        ("Ada", "ok, Ada.", True),
        ("Zoë", "zoë do it", True),
    ],
)
def test_names_match_whole_words_only(name, said, hit):
    assert bool(name_pattern(name).search(said)) is hit


def test_an_utterance_waits_for_the_next_listen_and_times_out_empty():
    async def run():
        h = Hearing()
        assert await h.next("c", "Claude", 0.05) is None
        h.deliver("said while busy")
        assert (await h.next("c", "Claude", 1))["text"] == "said while busy"
        later = asyncio.create_task(h.next("c", "Claude", 2))
        await asyncio.sleep(0.01)
        h.deliver("said while waiting")
        assert (await later)["text"] == "said while waiting"
        with pytest.raises(ValueError):
            await h.next("c", None, 601)
        with pytest.raises(ValueError):
            await h.next("c", "x" * 65, 1)

    asyncio.run(run())


def test_a_caller_that_hangs_up_stops_waiting_and_loses_nothing():
    async def run():
        h = Hearing()
        gone = asyncio.get_running_loop().create_future()
        waiting = asyncio.create_task(h.next("c", None, 5, gone))
        await asyncio.sleep(0.01)
        gone.set_result(b"")
        assert await waiting is None
        heard = h.deliver("after the hang up")
        assert heard["to"] == "c"
        taken = await h.next("c", None, 1)
        h.give_back("c", taken)
        assert (await h.next("c", None, 1))["text"] == "after the hang up"

    asyncio.run(run())


def test_a_listen_whose_caller_hung_up_returns_nothing_and_keeps_the_utterance():
    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app"):
                assert await control(h, op="listen", client="mcp_1", timeout_s=5) == {"value": None}
                assert h.hearing.deliver("still here")["to"] == "mcp_1"
                assert (await held_open(h, op="listen", client="mcp_1", timeout_s=5))["value"]["text"] == "still here"

    asyncio.run(run())


def test_listen_needs_the_app():
    async def run():
        h = Hub(None)
        result = await control(h, op="listen", client="mcp_1", timeout_s=0.05)
        assert result == {"error": NOT_RUNNING}

    asyncio.run(run())


def test_push_to_talk_reaches_the_listening_agent_and_not_the_planner(monkeypatch):
    """The app's audio path end to end: PCM16 media frames and input.audio.end
    on the app's WebSocket, the brain's control socket (Hub.control), an MCP
    client calling freefall_listen."""

    async def transcribe(pcm, rate):
        assert rate == 24000 and len(pcm) == 4800 * 2
        return "Claude, check the build"

    monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
    monkeypatch.setattr("freefall.server.session.heard_speech", lambda *_: True)

    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                started = []

                async def start(*a, **k):
                    started.append(a)

                s.start = start

                class HubBridge(Bridge):
                    async def call(self, op, **args):
                        result = await held_open(h, op=op, client=self.client, **args)
                        if "error" in result:
                            raise ValueError(result["error"])
                        return result["value"]

                async with create_connected_server_and_client_session(build(HubBridge())) as c:
                    listen = asyncio.create_task(c.call_tool("freefall_listen", {"timeout_s": 5, "name": "Claude"}))
                    for _ in range(100):
                        if h.hearing.alive():
                            break
                        await asyncio.sleep(0.01)
                    await ws.send(HEADER.pack(2, 0.6, 1) + b"\x00\x20" * 4800)
                    await ws.send(json.dumps({"type": "input.audio.end", "data": {}}))
                    heard = json.loads((await listen).content[0].text)
                    assert heard["heard"] and heard["text"] == "Claude, check the build"
                    assert heard["addressed"] == "Claude" and heard["to"] == "Claude"
                    assert not started
                    quiet = await c.call_tool("freefall_listen", {"timeout_s": 0.05})
                    assert json.loads(quiet.content[0].text) == {"heard": False}

    asyncio.run(run())


def test_addressed_only_answers_only_a_named_agent():
    clock = Clock()
    h = Hearing(clock=clock)
    listening(h, clock, "a", "Claude")
    assert h.deliver("what is for dinner", named_only=True) is None
    assert h.deliver("Claude, what is for dinner", named_only=True)["to"] == "Claude"
    assert h.deliver("what is for dinner")["to"] == "Claude"  # the other talk modes: the last caller


@pytest.mark.parametrize("addressed_only", [False, True])
def test_the_wake_word_mode_drops_unnamed_speech_and_says_where_speech_went(monkeypatch, addressed_only):
    said = iter(["is the oven on", "Claude, open the build log"])

    async def transcribe(pcm, rate):
        return next(said)

    monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
    monkeypatch.setattr("freefall.server.session.heard_speech", lambda *_: True)

    async def run():
        h = hub()
        h.hearing.touch("chat", name="Claude").listens = True
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                s.addressed_only = addressed_only
                started = []

                async def start(*a, **k):
                    started.append(a)

                s.start = start
                for _ in range(2):
                    await s.listen(b"\x00\x20" * 4800)
                    if _ == 0:
                        assert len(h.hearing.listeners["chat"].heard) == (0 if addressed_only else 1)
                label = await until(ws, "computer.label.updated", detail="Sent to Claude")
                assert label["label"] == s.status
                heard = [u["text"] for u in h.hearing.listeners["chat"].heard]
                assert heard == (
                    ["Claude, open the build log"]
                    if addressed_only
                    else ["is the oven on", "Claude, open the build log"]
                )
                assert not started

    asyncio.run(run())


@pytest.mark.parametrize("bad", ["yes", 1, None])
def test_addressed_only_must_be_true_or_false(bad):
    async def run():
        async with client() as (_, s):
            with pytest.raises(ValueError, match="addressed_only"):
                await s.create({"modes": ["dry-run"], "addressed_only": bad})

    asyncio.run(run())


def test_the_app_hears_each_change_to_the_agents_present():
    clock = Clock()
    h = Hearing(clock=clock, ttl_s=60)
    told = []
    h.on_change = told.append
    h.touch("a", "claude-code")  # appears, unnamed: shown as its kind
    h.touch("a", "claude-code")  # nothing changed: nothing told
    h.give_name("a", "Ada")  # the user named it in the app
    with pytest.raises(ValueError, match="unknown agent"):
        h.give_name("nobody", "x")
    assert told == [
        [dict(id="a", name=None, kind="claude-code", listening=False)],
        [dict(id="a", name="Ada", kind="claude-code", listening=False)],
    ]
    clock.t += 61
    h.sweep()  # gone quiet
    assert told[-1] == []


def test_a_name_the_user_gave_wins_and_reaches_the_agent():
    async def run():
        clock = Clock()
        h = Hearing(clock=clock)
        told = []
        h.on_change = told.append
        h.touch("a", "codex")
        assert await h.next("a", "codex-chat", 0.01) is None  # listens once under its own name
        h.give_name("a#codex-chat", "Ada")  # the user names it in the app (agents.updated id)
        waiting = asyncio.create_task(h.next("a", "codex-chat", 2))
        await asyncio.sleep(0.01)
        assert told[-1][-1] == dict(id="a#codex-chat", name="Ada", kind="codex", listening=True)
        assert h.whoami("a") == dict(id="a#codex-chat", name="Ada", given="Ada", kind="codex")
        assert h.deliver("Ada, open the notes")["addressed"] == "Ada"
        assert (await waiting)["to"] == "Ada"
        assert told[-1][0]["listening"] is False
        assert h.deliver("codex chat, hello")["addressed"] is None  # its own name no longer reaches it

    asyncio.run(run())


def test_the_app_session_gets_the_agents_and_names_one(monkeypatch):
    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                assert (await until(ws, "agents.updated"))["agents"] == []  # sent when the app connects
                await control(h, op="tasks", client="mcp_1", kind="claude-code")
                shown = await until(ws, "agents.updated")
                assert shown["agents"] == [dict(id="mcp_1", name=None, kind="claude-code", listening=False)]
                await ws.send(json.dumps({"type": "agent.name", "data": {"id": "mcp_1", "name": "Ada"}}))
                shown = await until(ws, "agents.updated")
                assert shown["agents"][0]["name"] == "Ada"
                me = await control(h, op="whoami", client="mcp_1")
                assert me["value"] == dict(id="mcp_1", name="Ada", given="Ada", kind="claude-code")

    asyncio.run(run())


def test_an_mcp_client_reads_who_it_is_and_says_its_kind():
    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app"):

                class HubBridge(Bridge):
                    async def call(self, op, **args):
                        result = await held_open(h, op=op, client=self.client, kind=self.kind(), **args)
                        if "error" in result:
                            raise ValueError(result["error"])
                        return result["value"]

                async with create_connected_server_and_client_session(build(HubBridge())) as c:
                    me = json.loads((await c.read_resource("freefall://agent")).contents[0].text)
                    assert me["kind"] == "mcp" and me["given"] is None and me["id"].startswith("mcp_")

    asyncio.run(run())


def test_unnamed_speech_goes_to_the_agent_waiting_not_one_that_stopped():
    async def run():
        clock = Clock()
        h = Hearing(clock=clock)
        waiting = asyncio.create_task(h.next("main", None, 2))
        await asyncio.sleep(0.01)
        clock.t += 1
        assert await h.next("other", "checker", 0.01) is None  # called last, but no longer waiting
        assert h.deliver("press it again")["to"] == "main"
        assert (await waiting)["text"] == "press it again"
        assert h.deliver("checker, are you there")["to"] == "checker"  # a name still reaches it

    asyncio.run(run())


def test_one_name_never_answers_for_two_agents_and_the_conversation_keeps_its_lines():
    """Jibran, Dec 16 2026 9:04 PM CST: the lead listened as "Claude" while a helper started from the same chat (one
    MCP connection) listened as "Claude" too and took his line. Each name is now one agent."""

    async def run():
        clock = Clock()
        h = Hearing(clock=clock)
        lead = asyncio.create_task(h.next("chat", "Claude", 2))
        await asyncio.sleep(0.01)
        with pytest.raises(ValueError, match="already answers to Claude"):
            await h.next("other-chat", "claude", 0.01)  # another connection, same name: refused
        helper = asyncio.create_task(h.next("chat", "freefall-speak", 2))  # same connection, its own name
        await asyncio.sleep(0.01)
        assert h.deliver("Claude, can you hear me")["to"] == "Claude"
        assert (await lead)["text"] == "Claude, can you hear me"
        clock.t += 1
        assert h.deliver("did you hear what I said")["to"] == "Claude"  # unnamed: still his conversation
        assert h.deliver("freefall speak, say hi")["to"] == "freefall-speak"
        assert (await helper)["text"] == "freefall speak, say hi"
        assert h.deliver("and you")["to"] == "freefall-speak"  # the named one is now the conversation
        with pytest.raises(ValueError, match="already answers to Claude"):
            h.give_name("chat#freefall-speak", "Claude")

    asyncio.run(run())
