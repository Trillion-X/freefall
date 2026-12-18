"""The actor rows: every recently active AI session on this computer, one plain row each.

One data function, `actor_rows()`, feeds every screen (the `freefall actors` command, the brain's
`actors.updated` events through `to_actor_shape()`, and the Mac panel). Its rows come from the V7.7 producer
(tools/actor-rows-from-ai-sessions/produce_actor_rows.py; every name and field path is data in its sources.json).
A row holds: name, chat (the row id), session, computer, model, provider, working_on, last active.

A fact the producer does not hold is printed as its plain word ("not recorded"), never guessed.
"""

from __future__ import annotations

import json
import subprocess
import tempfile
import os
from datetime import datetime
from pathlib import Path

from . import tools_root
from typing import Any, Callable

SETTINGS = Path(__file__).with_name("actors.json")

Runner = Callable[..., Any]


def load_settings(path: Path = SETTINGS) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def read_producer(settings: dict | None = None, runner: Runner = subprocess.run) -> list[dict]:
    """The producer's rows, as its program writes them (JSON). Raises on a non-zero exit."""
    s = settings or load_settings()
    program = (tools_root.root() / s["producer"]["path"]).resolve()
    with tempfile.TemporaryDirectory() as scratch:
        rows_file = Path(scratch) / "rows.json"
        done = runner(
            ["python3", "-I", str(program), "--out", str(rows_file)],
            capture_output=True,
            text=True,
            timeout=s["producer"]["timeout_seconds"],
            check=False,
        )
        if done.returncode != 0:
            raise RuntimeError(f"producer exited {done.returncode}: {done.stderr.strip()[:500]}")
        return json.loads(rows_file.read_text(encoding="utf-8"))


def _local_time(stamp: str | None) -> str | None:
    if not stamp:
        return None
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone().strftime("%b %d, %I:%M %p %Z")


def _route_where(session: str, provider: str, settings: dict) -> dict | None:
    """The chat's own id in the environment name its provider's session route needs (actors.json session_env), so
    the wake rules (wake.json) find the route. None when the provider has no such name here."""
    env = settings.get("session_env", {}).get(provider)
    return {env: session} if env and session else None


def actor_rows(producer_rows: list[dict], settings: dict | None = None, seat_of=None) -> list[dict]:
    """Each producer row as one actor row. A missing fact is the plain word from `words.not_recorded`.
    `seat_of(session_id)` gives the seat's {name, voice} when the session has one: the row takes both. `route` is set
    only when the row names its own route (a fixture or a producer that gives one); `route_where` is the id a wake
    route needs."""
    settings = settings or load_settings()
    missing = settings["words"]["not_recorded"]
    rows = []
    for row in producer_rows:
        seat = seat_of(row.get("session_id")) if seat_of and row.get("session_id") else None
        session = row.get("session_id") or missing
        provider = row.get("provider") or missing
        rows.append(
            {
                "name": (seat or {}).get("name") or row.get("name") or missing,
                "chat": row.get("id") or missing,
                "session": session,
                "computer": row.get("computer") or missing,
                "model": row.get("model") or missing,
                "provider": provider,
                "voice": (seat or {}).get("voice") or row.get("voice"),
                "working_on": row.get("working_on"),
                "last_active": _local_time(row.get("last_active_at")),
                "route": row.get("route"),
                "route_where": _route_where(session, provider, settings),
            }
        )
    return rows


def read_brain_rows(settings: dict | None = None, runner: Runner = subprocess.run, seat_of=None) -> list[dict]:
    """The actor rows the brain uses. FREEFALL_ACTORS_FILE (a JSON array of actor rows, the shape actor_rows gives)
    replaces the producer: the proofs start the brain with fixture actors this way, never with the sessions on this
    computer. Otherwise the producer's rows."""
    path = os.environ.get("FREEFALL_ACTORS_FILE")
    if path:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    return actor_rows(read_producer(settings, runner), settings, seat_of)


def shape_rows(rows: list[dict]) -> list[dict]:
    """Actor rows as the protocol's Actor (protocol/freefall-protocol.v1.json: id, name, voice, working_on, speaking).
    The producer does not say when a voice is playing, so speaking is false until a voice reports it."""
    return [
        {"id": row["chat"], "name": row["name"], "voice": row["voice"], "working_on": row["working_on"], "speaking": False}
        for row in rows
    ]


def to_actor_shape(producer_rows: list[dict], settings: dict | None = None, seat_of=None) -> list[dict]:
    return shape_rows(actor_rows(producer_rows, settings, seat_of))
