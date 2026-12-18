"""The actor rows: every AI chat the person has, one plain row each.

One data function, `actor_rows()`, feeds every screen. It reads the trillion command's listing
(`actors.json` names the argv and the plain words) and flattens groups -> AIs -> chats into rows:
name, chat, session, computer, model, provider, stage, working_on and when it was last seen.

A fact the listing does not hold is printed as its plain word ("not recorded"), never guessed.
"""

from __future__ import annotations

import json
import subprocess
from datetime import datetime
from pathlib import Path
from typing import Any, Callable

SETTINGS = Path(__file__).with_name("actors.json")

Runner = Callable[..., Any]


def load_settings(path: Path = SETTINGS) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def read_listing(settings: dict | None = None, runner: Runner = subprocess.run) -> dict:
    """The listing as the trillion command prints it (JSON). Raises on a non-zero exit."""
    s = settings or load_settings()
    done = runner(
        s["listing"]["argv"],
        capture_output=True,
        text=True,
        timeout=s["listing"]["timeout_seconds"],
        check=False,
    )
    if done.returncode != 0:
        raise RuntimeError(f"listing exited {done.returncode}: {done.stderr.strip()[:500]}")
    return json.loads(done.stdout)


def stage_of(chat: dict, words: dict) -> str:
    if chat.get("busy"):
        return words["stage_in_progress"]
    if chat.get("ready"):
        return words["stage_ready"]
    return words["stage_away"]


def _local_time(stamp: str | None) -> str | None:
    if not stamp:
        return None
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone().strftime("%b %d, %I:%M %p %Z")


def actor_rows(listing: dict, settings: dict | None = None) -> list[dict]:
    """Every chat of every AI in the listing as one row. Facts the listing does not hold are the
    plain word from `words.not_recorded`."""
    words = (settings or load_settings())["words"]
    missing = words["not_recorded"]
    rows: list[dict] = []
    for group in listing.get("groups", []):
        for ai in group.get("ais", []):
            for chat in ai.get("chats", []):
                rows.append(
                    {
                        "name": ai.get("name") or missing,
                        "chat": chat.get("id"),
                        "session": chat.get("agent_id") or missing,
                        "computer": chat.get("computer") or missing,
                        "model": chat.get("model") or missing,
                        "provider": chat.get("provider") or missing,
                        "stage": stage_of(chat, words),
                        "working_on": chat.get("working_on"),
                        "last_seen": _local_time(chat.get("seen_at")),
                    }
                )
    return rows
