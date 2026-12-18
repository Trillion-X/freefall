"""Thin glue calling canonical tool-registry tools/proactive-next-step.

Zero PII-redaction, prompt-fencing, or approval-gate logic lives here: every call
delegates to tools/proactive-next-step/do-work/proactive-next-step.mjs.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .. import tools_root

_REL = Path("proactive-next-step/do-work/proactive-next-step.mjs")
_SEARCH_PATHS = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical proactive-next-step")
    return found


def module_path() -> Path:
    bundled = tools_root.root() / _REL
    if bundled.exists():
        return bundled
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    candidate = reg / "tools" / _REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical proactive-next-step module not found at {bundled} or {candidate}")


_RUNNER = """
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { mod, op, arg } = JSON.parse(readFileSync(0, 'utf8'));
const m = await import(pathToFileURL(mod).href);
try {
  let out;
  if (op === 'propose') out = { ok: true, result: await m.proposeNextStep(arg.observation, arg.options || {}) };
  else if (op === 'decide') out = { ok: true, result: m.approveSuggestion(arg.suggestion, arg.decision) };
  else if (op === 'put_req') out = { ok: true, result: m.buildSuggestionPutRequest(arg.suggestion, arg.made_by || 'ai:proactive') };
  else out = { ok: false, error: 'unknown op: ' + op };
  process.stdout.write(JSON.stringify(out));
} catch (err) {
  process.stdout.write(JSON.stringify({ ok: false, code: err?.code ?? 'refused', error: String(err?.message ?? err) }));
}
"""


def _run(op: str, arg: dict, timeout_s: float = 30.0) -> dict:
    payload = {"mod": str(module_path()), "op": op, "arg": arg}
    res = subprocess.run(
        [_node(), "--input-type=module", "-e", _RUNNER],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        timeout=timeout_s,
        check=True,
    )
    out = json.loads(res.stdout)
    if not out.get("ok"):
        raise ValueError(out.get("error") or "proactive-next-step refused")
    return out["result"]


def propose_next_step(observation: dict, options: dict | None = None) -> dict:
    return _run("propose", {"observation": observation, "options": options or {}}, timeout_s=30.0)


def decide_suggestion(suggestion: dict, verdict: str, actor: str = "person") -> dict:
    return _run("decide", {"suggestion": suggestion, "decision": {"verdict": verdict, "approved_by": actor}}, timeout_s=10.0)


def build_suggestion_put_request(suggestion: dict, made_by: str = "ai:proactive") -> dict:
    return _run("put_req", {"suggestion": suggestion, "made_by": made_by}, timeout_s=10.0)
