"""Thin glue calling the canonical registry dispatch-or-spawn engine.

Zero routing or modality rules live here: every decision is delegated to
tools/keep-and-wake-ai-sessions-on-this-computer/harness/dispatch-or-spawn.mjs.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .. import tools_root

_REL = Path("keep-and-wake-ai-sessions-on-this-computer/harness/dispatch-or-spawn.mjs")
_SEARCH_PATHS = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical dispatch-or-spawn")
    return found


def module_path() -> Path:
    bundled = tools_root.root() / _REL
    if bundled.exists():
        return bundled
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    candidate = reg / "tools" / _REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical dispatch-or-spawn module not found at {bundled} or {candidate}")


_RUNNER = """
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { mod, op, args } = JSON.parse(readFileSync(0, 'utf8'));
const m = await import(pathToFileURL(mod).href);
const out = op === 'filter'
  ? m.filterActorSurfaces(args.surfaces, args.filter)
  : m.decideDispatch(args.trigger, args.sessions, args.options);
process.stdout.write(JSON.stringify(out));
"""


def decide_dispatch(trigger: dict, sessions: list[dict], options: dict | None = None) -> dict:
    payload = {"mod": str(module_path()), "op": "decide", "args": {"trigger": trigger, "sessions": sessions, "options": options or {}}}
    res = subprocess.run([_node(), "--input-type=module", "-e", _RUNNER], input=json.dumps(payload), capture_output=True, text=True, timeout=10, check=True)
    return json.loads(res.stdout)


def filter_actor_surfaces(surfaces: list[dict], filt: dict | None = None) -> list[dict]:
    payload = {"mod": str(module_path()), "op": "filter", "args": {"surfaces": surfaces, "filter": filt or {}}}
    res = subprocess.run([_node(), "--input-type=module", "-e", _RUNNER], input=json.dumps(payload), capture_output=True, text=True, timeout=10, check=True)
    return json.loads(res.stdout)
