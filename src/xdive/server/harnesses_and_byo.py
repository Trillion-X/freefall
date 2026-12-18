"""Thin glue calling canonical tool-registry V80-7 route-model-calls harness & BYO tools.

Zero harness-probing, URL-validation, or BYO-model store logic lives here:
every operation delegates directly to:
  - tools/route-model-calls/do-work/harnesses-and-byo.mjs
  - tools/route-model-calls/read-data/agent-harnesses.json
  - tools/route-model-calls/read-data/byo-providers.json
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .. import tools_root

_HARNESSES_AND_BYO_REL = Path("route-model-calls/do-work/harnesses-and-byo.mjs")
_SEARCH_PATHS = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"),
)


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical route-model-calls harnesses-and-byo tool")
    return found


def _registry_tools_dir() -> Path:
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    return reg / "tools"


def harnesses_and_byo_script_path() -> Path:
    bundled = tools_root.root() / _HARNESSES_AND_BYO_REL
    if bundled.exists():
        return bundled
    candidate = _registry_tools_dir() / _HARNESSES_AND_BYO_REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical route-model-calls harnesses-and-byo script not found at {bundled} or {candidate}")


def _run_cli(verb: str, payload: dict, *, timeout_s: float = 15.0) -> dict:
    script = harnesses_and_byo_script_path()
    res = subprocess.run(
        [_node(), str(script), verb],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        timeout=timeout_s,
    )
    lines = (res.stdout or "").strip().splitlines()
    line = lines[-1] if lines else ""
    if not line:
        raise ValueError((res.stderr or f"{script.name} {verb} failed").strip()[:300])
    parsed = json.loads(line)
    if res.returncode != 0 or "error" in parsed:
        raise ValueError(parsed.get("error") or f"{script.name} {verb} refused")
    return parsed["result"]


# ------------------------------------------------------------------ Canonical Operations


def list_harnesses(
    *,
    path_env: str | None = None,
    apps_dir: str | list[str] | None = None,
    extra_harnesses: list[dict] | None = None,
    env: dict[str, str] | None = None,
) -> dict:
    req: dict = {}
    if path_env is not None:
        req["path_env"] = path_env
    if apps_dir is not None:
        req["apps_dir"] = apps_dir
    if extra_harnesses is not None:
        req["extra_harnesses"] = extra_harnesses
    if env is not None:
        req["env"] = env
    return _run_cli("list-harnesses", req)


def list_byo_provider_templates() -> list[dict]:
    out = _run_cli("list-providers", {})
    return list(out.get("providers") or [])


def validate_custom_model_entry(entry: dict) -> dict:
    return _run_cli("validate-model", {"entry": entry})


def upsert_custom_model(store: dict | list | None, entry: dict) -> dict:
    return _run_cli("upsert-model", {"store": store or {"schema_version": 1, "models": []}, "entry": entry})


def remove_custom_model(store: dict | list | None, model_id: str) -> dict:
    return _run_cli("remove-model", {"store": store or {"schema_version": 1, "models": []}, "id": model_id})


# ------------------------------------------------------------------ Persistence Helpers


def default_byo_models_path() -> Path:
    override = os.environ.get("FREEFALL_BYO_MODELS_FILE")
    return Path(override) if override else Path.home() / ".xdive" / "byo-models.json"


def _atomic_write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    try:
        os.chmod(tmp, 0o600)
    except OSError:
        pass
    os.replace(tmp, path)


def load_byo_models_file(path: Path) -> dict:
    if not path.exists():
        return {"schema_version": 1, "models": []}
    raw = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(raw, list):
        return {"schema_version": 1, "models": [m for m in raw if isinstance(m, dict)]}
    if isinstance(raw, dict) and isinstance(raw.get("models"), list):
        return {
            "schema_version": int(raw.get("schema_version") or 1),
            "models": [m for m in raw["models"] if isinstance(m, dict)],
        }
    return {"schema_version": 1, "models": []}


def save_byo_models_file(path: Path, store: dict) -> None:
    models = store.get("models") if isinstance(store, dict) else []
    payload = {
        "schema_version": int(store.get("schema_version") or 1) if isinstance(store, dict) else 1,
        "models": [m for m in (models or []) if isinstance(m, dict)],
    }
    _atomic_write_json(path, payload)
