"""Thin glue calling the canonical registry screen-layer put-item engine.

Zero placement validation or persistence rules live here: every operation is
delegated to tools/drive-the-screen/read-data/put-item.mjs.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .. import tools_root

_REL = Path("drive-the-screen/read-data/put-item.mjs")
_SEARCH_PATHS = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical put-item")
    return found


def module_path() -> Path:
    bundled = tools_root.root() / _REL
    if bundled.exists():
        return bundled
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    candidate = reg / "tools" / _REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical put-item module not found at {bundled} or {candidate}")


_RUNNER = """
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { mod, op, items, arg } = JSON.parse(readFileSync(0, 'utf8'));
const m = await import(pathToFileURL(mod).href);
try {
  let out;
  if (op === 'put') out = { ok: true, ...m.putItemInStore(items, arg) };
  else if (op === 'clear') out = { ok: true, ...m.clearPlacedItems(items, arg) };
  else if (op === 'list') out = { ok: true, items: m.listPlacedItems(items, arg) };
  else out = { ok: false, error: 'unknown op: ' + op };
  process.stdout.write(JSON.stringify(out));
} catch (err) {
  process.stdout.write(JSON.stringify({ ok: false, code: err?.code ?? 'refused', error: String(err?.message ?? err) }));
}
"""


def _run(op: str, items: list[dict], arg: dict) -> dict:
    payload = {"mod": str(module_path()), "op": op, "items": items, "arg": arg}
    res = subprocess.run([_node(), "--input-type=module", "-e", _RUNNER], input=json.dumps(payload), capture_output=True, text=True, timeout=10, check=True)
    out = json.loads(res.stdout)
    if not out.get("ok"):
        raise ValueError(out.get("error") or "put-item refused")
    return out


def put_item(items: list[dict], req: dict) -> tuple[dict, list[dict]]:
    out = _run("put", items, req)
    return out["placed"], out["items"]


def clear_items(items: list[dict], filt: dict) -> tuple[int, list[dict]]:
    out = _run("clear", items, filt)
    return int(out["removed"]), out["items"]


def list_items(items: list[dict], filt: dict) -> list[dict]:
    out = _run("list", items, filt)
    return out["items"]
