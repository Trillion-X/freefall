"""Speech never waits for an agent that is not listening: it wakes the agent's chat.

When the person speaks to an agent (by name, or as the conversation they are
in) and that agent is not inside freefall_listen, the brain hands its chat the
words as a new turn with the chat's own command (src/freefall/wake.json: `t3
thread send` for a T3 Code thread, `claude --resume` for a Claude Code
session). The chat answers out loud with freefall_act say. If no call comes
from that agent within `hold_after_s`, Freefall says a short holding line
naming who is taking it.

Each agent's MCP server reports which chat it belongs to: the values of the
environment variables the routes need (`where_of`), checked to be plain ids.
The command runs without a shell, its words on standard input.
"""

from __future__ import annotations

import asyncio
import json
import os
import re
import shutil
from importlib.resources import files
from pathlib import Path

# The person's own routes (FREEFALL_WAKE_RULES: a file of the same shape) replace the shipped ones.
RULES = json.loads(
    Path(os.environ["FREEFALL_WAKE_RULES"]).read_text(encoding="utf-8")
    if os.environ.get("FREEFALL_WAKE_RULES")
    else files("freefall").joinpath("wake.json").read_text(encoding="utf-8")
)
# A chat id: letters, digits and : . _ @ / - only, so it can only ever be one argument.
SAFE_ID = re.compile(r"^[A-Za-z0-9:._@/-]{1,200}$")
RUN_TIMEOUT_S = 30.0


def where_of(env=os.environ) -> dict[str, str]:
    """The chat ids this process inherited that some route needs."""
    names = {n for row in RULES["routes"] for n in row["needs"]}
    return {n: env[n] for n in sorted(names) if SAFE_ID.match(env.get(n) or "")}


def clean_where(where) -> dict[str, str]:
    if not isinstance(where, dict):
        return {}
    return {k: v for k, v in where.items() if isinstance(k, str) and isinstance(v, str) and SAFE_ID.match(v)}


def command(where: dict[str, str]) -> list[str] | None:
    """The first route this chat has, filled in and found on this Mac, else None."""
    path = os.pathsep.join([os.environ.get("PATH", ""), *(os.path.expanduser(p) for p in RULES["search_path"])])
    for row in RULES["routes"]:
        if not all(n in where for n in row["needs"]):
            continue
        program = shutil.which(row["run"][0], path=path)
        if program is None:
            continue
        return [program, *(re.sub(r"\{(\w+)\}", lambda m: where[m.group(1)], a) for a in row["run"][1:])]
    return None


def message(heard: dict, name: str) -> str:
    return RULES["message"].format(text=heard["text"], heard_at=heard["heard_at"], name=name)


def holding_line(name: str) -> str:
    return RULES["hold"].format(name=name)


async def run(argv: list[str], words: str) -> str | None:
    """Hand the chat its turn; None when it took it, else a short reason (never the words)."""
    try:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.PIPE,
        )
    except OSError as exc:
        return type(exc).__name__
    try:
        async with asyncio.timeout(RUN_TIMEOUT_S):
            _, err = await proc.communicate(words.encode())
    except TimeoutError:
        return None  # still running its turn (claude --resume --print): it took the words
    if proc.returncode:
        return f"exit {proc.returncode}: {err.decode(errors='replace').strip()[:200]}"
    return None
