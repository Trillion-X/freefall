"""Each actor's voice is kept on its actor row, wherever the rows live (actors.py), and nowhere else."""

import asyncio
import json
import shlex
import sys

import pytest

from freefall import actors
from freefall.actors import ActorRows
from freefall.config import ConfigError, load_config
from test_server import send, until
from test_task_ids_across_sessions import app_session, hub
from ws_test_server import owner_fields, socket_dir, ws_connection

# A store outside the brain, as the actor_voice_set command sees it: reads {"name", "voice"} on stdin and keeps
# that voice on the row of that name (or alias) in the JSON file named by its argument.
KEEP = """
import json, sys
path = sys.argv[1]
asked = json.load(sys.stdin)
rows = json.load(open(path))
row = next(r for r in rows if r["name"] == asked["name"] or asked["name"] in r.get("aliases", []))
row["voice"] = asked["voice"]
json.dump(rows, open(path, "w"))
"""


def commands(tmp_path, rows):
    store = tmp_path / "store.json"
    store.write_text(json.dumps(rows))
    script = tmp_path / "keep.py"
    script.write_text(KEEP)
    py = shlex.quote(sys.executable)
    return store, ActorRows(
        f"cat {shlex.quote(str(store))}", f"{py} -I {shlex.quote(str(script))} {shlex.quote(str(store))}"
    )


def test_the_file_rows_keep_and_clear_a_voice_by_name_or_alias(tmp_path):
    rows = ActorRows(path=tmp_path / "actors.json")
    assert rows.rows() == []
    rows.set_voice("Ada", "record:voice:clive")
    assert actors.voices(rows.rows()) == {"Ada": "record:voice:clive"}
    (tmp_path / "actors.json").write_text(
        json.dumps([{"id": "ai:ada", "name": "Ada", "aliases": ["claude code"], "voice": "record:voice:clive"}])
    )
    assert actors.voices(rows.rows()) == {"Ada": "record:voice:clive", "claude code": "record:voice:clive"}
    rows.set_voice("claude code", "record:voice:lewis")  # an alias names the same row
    assert [(r["id"], r["voice"]) for r in rows.rows()] == [("ai:ada", "record:voice:lewis")]
    rows.set_voice("Ada", None)
    assert actors.voices(rows.rows()) == {}
    assert rows.rows()[0]["voice"] is None


def test_command_rows_are_read_and_written_where_they_live(tmp_path):
    store, rows = commands(tmp_path, [{"id": "ai:theo", "name": "Theo", "voice": None, "working_on": "the edit"}])
    assert actors.voices(rows.rows()) == {}
    rows.set_voice("Theo", "record:voice:daniel")
    assert json.loads(store.read_text())[0]["voice"] == "record:voice:daniel"
    assert actors.voices(rows.rows()) == {"Theo": "record:voice:daniel"}
    assert not (tmp_path / "actors.json").exists()


def test_a_row_that_is_not_an_actor_row_is_left_out(tmp_path):
    path = tmp_path / "actors.json"
    path.write_text(
        json.dumps(
            [
                {"name": "Ada", "voice": "record:voice:clive"},
                {"voice": "record:voice:x"},
                {"name": "", "voice": "record:voice:x"},
                {"name": "Bo", "voice": 3},
                {"name": "Cy", "voice": ""},
                {"name": "Di", "aliases": "di"},
                "Ed",
            ]
        )
    )
    assert [r["name"] for r in ActorRows(path=path).rows()] == ["Ada"]
    for text in ("{}", "not json"):
        path.write_text(text)
        with pytest.raises(ValueError):
            ActorRows(path=path).rows()


def test_a_failing_command_says_why(tmp_path):
    with pytest.raises(ValueError, match="no such row"):
        ActorRows("echo 'no such row' >&2; exit 3", "true").rows()
    with pytest.raises(ValueError, match="exit 4"):
        ActorRows("echo []", "exit 4").set_voice("Ada", "record:voice:clive")
    with pytest.raises(ValueError, match="together"):
        ActorRows("echo []", "")


def test_both_commands_are_set_together_or_neither(monkeypatch):
    with pytest.raises(ConfigError, match="together"):
        load_config(overrides={"actor_rows": "cat rows.json"})
    cfg = load_config(overrides={"actor_rows": "cat rows.json", "actor_voice_set": "keep-voice"})
    assert (cfg.actor_rows, cfg.actor_voice_set) == ("cat rows.json", "keep-voice")


def test_a_thousand_actors_each_speak_in_their_own_voice():
    """No count of voices is built in: every row's voice is spoken for its actor."""
    h = hub()
    rows = [{"id": f"ai:{i}", "name": f"Actor {i}", "voice": f"record:voice:v{i}"} for i in range(1000)]
    h.set_actors(rows)
    assert len(h.hearing.voices) == 1000
    for i in (0, 499, 999):
        h.hearing.touch(f"mcp_{i}", name=f"Actor {i}")
        assert h.hearing.voice_for(f"mcp_{i}") == f"record:voice:v{i}"
    assert h.actors[999] == {
        "id": "ai:999",
        "name": "Actor 999",
        "voice": "record:voice:v999",
        "working_on": None,
        "speaking": False,
    }


def test_the_app_picks_a_voice_and_gets_the_rows_back(tmp_path):
    """voices.set from the app is kept on the actor row; the app is told the rows as they are now."""

    async def run():
        h = hub()
        store, h.actor_rows = commands(
            tmp_path, [{"id": "ai:ada", "name": "Ada", "aliases": ["claude"], "voice": None, "working_on": "the edit"}]
        )
        await h.read_actors()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, _):
                assert (await until(ws, "actors.updated"))["actors"][0]["voice"] is None
                await send(ws, "voices.set", agents={"claude": "record:voice:clive"})
                shown = await until(ws, "actors.updated")
                assert shown["actors"] == [
                    {
                        "id": "ai:ada",
                        "name": "Ada",
                        "voice": "record:voice:clive",
                        "working_on": "the edit",
                        "speaking": False,
                    }
                ]
                # by alias too: the app shows "claude" (the name its MCP client goes by) in Ada's voice
                assert shown["agent_voices"] == {"Ada": "record:voice:clive", "claude": "record:voice:clive"}
        assert json.loads(store.read_text())[0]["voice"] == "record:voice:clive"
        assert h.hearing.voices == {"Ada": "record:voice:clive", "claude": "record:voice:clive"}

    asyncio.run(run())


def test_session_created_carries_each_actors_voice_by_name_and_alias():
    async def run():
        h = hub()
        h.set_actors([{"id": "ai:ada", "name": "Ada", "aliases": ["claude"], "voice": "record:voice:clive"}])
        with socket_dir() as tmp:
            async with ws_connection(h.websocket, f"{tmp}/app") as ws:
                await send(ws, "session.create", mode="dry-run", modes=["dry-run"], **owner_fields())
                created = await until(ws, "session.created", brain="freefall/0.2")
                assert created["agent_voices"] == {"Ada": "record:voice:clive", "claude": "record:voice:clive"}

    asyncio.run(run())
