"""Thin glue calling existing canonical tool-registry tools/guided-tours.

Zero tour-engine, cursor, or condition-evaluation logic lives here: every step,
advance check, and trigger lookup delegates to tools/guided-tours/do-work/tours.mjs
with pure DATA tours from src/xdive/tours.json.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from importlib.resources import files
from pathlib import Path

from .. import tools_root

_REL = Path("guided-tours/do-work/tours.mjs")
_SEARCH_PATHS = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical guided-tours")
    return found


def script_path() -> Path:
    bundled = tools_root.root() / _REL
    if bundled.exists():
        return bundled
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    candidate = reg / "tools" / _REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical guided-tours script not found at {bundled} or {candidate}")


def load_tours() -> list[dict]:
    override = os.environ.get("FREEFALL_TOURS_FILE")
    raw = Path(override).read_text(encoding="utf-8") if override else files("xdive").joinpath("tours.json").read_text(encoding="utf-8")
    data = json.loads(raw)
    tours = data.get("tours") if isinstance(data, dict) else data
    if not isinstance(tours, list):
        raise ValueError("tours.json must contain a list of walkthrough-definition records")
    return tours


def get_tour(tour_id: str | None = None) -> dict:
    tours = load_tours()
    if not tours:
        raise ValueError("no tours defined in tours.json")
    if not tour_id:
        return tours[0]
    for tour in tours:
        if tour.get("id") == tour_id:
            return tour
    raise ValueError(f"unknown tour: {tour_id}")


def matches_voice_phrase(text: str) -> str | None:
    """Return a tour id if spoken text asks to open/replay a tour."""
    norm = " ".join((text or "").strip().lower().split())
    if not norm:
        return None
    for tour in load_tours():
        for phrase in tour.get("voice_phrases") or []:
            if phrase.lower() in norm:
                return str(tour["id"])
    return None


def _run(verb: str, payload: dict) -> dict:
    res = subprocess.run(
        [_node(), str(script_path()), verb],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        timeout=10,
    )
    line = (res.stdout or "").strip().splitlines()[-1] if (res.stdout or "").strip() else ""
    if not line:
        raise ValueError((res.stderr or f"guided-tours {verb} failed").strip()[:300])
    parsed = json.loads(line)
    if res.returncode != 0 or "error" in parsed:
        raise ValueError(parsed.get("error") or f"guided-tours {verb} refused")
    return parsed["result"]


def step_tour(tour: dict, action: str, cursor: dict | None = None, *, answer=None, step_id: str | None = None) -> dict:
    req: dict = {"tour": tour, "action": action}
    if cursor is not None:
        req["cursor"] = cursor
    if answer is not None:
        req["answer"] = answer
    if step_id is not None:
        req["step_id"] = step_id
    return _run("step", req)


def may_advance(condition: dict, signals: dict) -> bool:
    out = _run("may-advance", {"condition": condition, "signals": signals})
    return bool(out.get("may_advance"))


def find_tour(event: dict, consumed_keys: list[str] | None = None) -> dict:
    return _run("find", {"tours": load_tours(), "event": event, "consumed_keys": consumed_keys or []})
