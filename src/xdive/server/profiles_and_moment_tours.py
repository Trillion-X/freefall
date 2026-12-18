"""Thin glue calling canonical tool-registry V80-3 & V80-4 tools.

Zero tour-compilation, capability-discovery, calibration-validation, or TTS
configuration logic lives here: every operation delegates directly to:
  - tools/let-an-ai-write-a-guided-tour-for-the-moment/do-work/compose-moment-tour.mjs
  - tools/person-profile/do-work/person-profile.mjs
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .. import tools_root

_MOMENT_TOUR_REL = Path("let-an-ai-write-a-guided-tour-for-the-moment/do-work/compose-moment-tour.mjs")
_PERSON_PROFILE_REL = Path("person-profile/do-work/person-profile.mjs")
_SEARCH_PATHS = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"),
)


def _node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_SEARCH_PATHS])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical moment-tour / person-profile tools")
    return found


def _registry_tools_dir() -> Path:
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    return reg / "tools"


def _resolve_script(rel: Path, label: str) -> Path:
    bundled = tools_root.root() / rel
    if bundled.exists():
        return bundled
    candidate = _registry_tools_dir() / rel
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical {label} script not found at {bundled} or {candidate}")


def moment_tour_script_path() -> Path:
    return _resolve_script(_MOMENT_TOUR_REL, "let-an-ai-write-a-guided-tour-for-the-moment")


def person_profile_script_path() -> Path:
    return _resolve_script(_PERSON_PROFILE_REL, "person-profile")


def default_tools_dir() -> Path:
    """Return the tools directory holding installed tool cards (registry preferred when present)."""
    reg_tools = _registry_tools_dir()
    if reg_tools.is_dir():
        return reg_tools
    return tools_root.root()


def _run_cli(script: Path, verb: str, payload: dict, *, timeout_s: float = 15.0) -> dict:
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


# ------------------------------------------------------------------ V80-3: AI-Conjured Moment Tours


def discover_capabilities(tools_dir: str | Path | None = None) -> list[dict]:
    target = str(Path(tools_dir) if tools_dir is not None else default_tools_dir())
    out = _run_cli(moment_tour_script_path(), "discover", {"tools_dir": target})
    return list(out.get("capabilities") or [])


def moment_tour_brief(
    person_profile: dict | None = None,
    current_context: dict | None = None,
    *,
    tools_dir: str | Path | None = None,
    capabilities: list[dict] | None = None,
    max_demos: int | None = None,
) -> dict:
    req: dict = {
        "person_profile": person_profile,
        "current_context": current_context or {},
    }
    if capabilities is not None:
        req["capabilities"] = capabilities
    else:
        req["tools_dir"] = str(Path(tools_dir) if tools_dir is not None else default_tools_dir())
    if max_demos is not None:
        req["max_demos"] = max_demos
    return _run_cli(moment_tour_script_path(), "brief", req)


def compile_moment_tour(
    spec: dict,
    *,
    earlier: dict | None = None,
    authored_by: str | None = None,
) -> dict:
    req: dict = {"spec": spec}
    if earlier is not None:
        req["earlier"] = earlier
    if authored_by is not None:
        req["authored_by"] = authored_by
    return _run_cli(moment_tour_script_path(), "compile", req)


# ------------------------------------------------------------------ V80-4: Unified Multimodal Actor Profiles


def create_profile(
    display_name: str,
    *,
    actor_id: str | None = None,
    actor_kind: str = "human",
    talk_shortcut: str | None = None,
    preferred_tts_engine: str | None = None,
    tts_tone: str | None = None,
) -> dict:
    req: dict = {"display_name": display_name, "actor_kind": actor_kind}
    if actor_id is not None:
        req["actor_id"] = actor_id
    if talk_shortcut is not None:
        req["talk_shortcut"] = talk_shortcut
    if preferred_tts_engine is not None:
        req["preferred_tts_engine"] = preferred_tts_engine
    if tts_tone is not None:
        req["tts_tone"] = tts_tone
    return _run_cli(person_profile_script_path(), "create", req)["profile"]


def update_calibration(profile: dict, kind: str, data: dict) -> dict:
    out = _run_cli(
        person_profile_script_path(),
        "update-calibration",
        {"profile": profile, "kind": kind, "data": data},
    )
    return out["profile"]


def set_custom_gesture(profile: dict, gesture_id: str, action_spec: dict) -> dict:
    out = _run_cli(
        person_profile_script_path(),
        "set-gesture",
        {"profile": profile, "gesture_id": gesture_id, "action_spec": action_spec},
    )
    return out["profile"]


def list_returnable_setups(profile: dict) -> dict:
    return _run_cli(person_profile_script_path(), "list-setups", {"profile": profile})


def validate_profile(profile: dict) -> dict:
    return _run_cli(person_profile_script_path(), "validate", {"profile": profile})


def get_tts_engine_config(engine_id: str = "caramel-2") -> dict:
    return _run_cli(person_profile_script_path(), "tts-config", {"engine_id": engine_id})["engine"]


# ------------------------------------------------------------------ Persistence Helpers


def default_profiles_path() -> Path:
    override = os.environ.get("FREEFALL_PROFILES_FILE")
    return Path(override) if override else Path.home() / ".xdive" / "actor-profiles.json"


def default_dynamic_tours_path() -> Path:
    override = os.environ.get("FREEFALL_DYNAMIC_TOURS_FILE")
    return Path(override) if override else Path.home() / ".xdive" / "moment-tours.json"


def _atomic_write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    os.replace(tmp, path)


def load_profiles_file(path: Path) -> tuple[dict[str, dict], str | None]:
    if not path.exists():
        return {}, None
    raw = json.loads(path.read_text(encoding="utf-8"))
    profiles = raw.get("profiles") if isinstance(raw, dict) else {}
    active = raw.get("active_profile_id") if isinstance(raw, dict) else None
    if not isinstance(profiles, dict):
        return {}, None
    return {str(k): v for k, v in profiles.items() if isinstance(v, dict)}, (str(active) if active else None)


def save_profiles_file(path: Path, profiles: dict[str, dict], active_profile_id: str | None) -> None:
    _atomic_write_json(path, {"profiles": profiles, "active_profile_id": active_profile_id})


def load_dynamic_tours_file(path: Path) -> dict[str, dict]:
    if not path.exists():
        return {}
    raw = json.loads(path.read_text(encoding="utf-8"))
    tours = raw.get("tours") if isinstance(raw, dict) else {}
    if not isinstance(tours, dict):
        return {}
    return {str(k): v for k, v in tours.items() if isinstance(v, dict)}


def save_dynamic_tours_file(path: Path, tours: dict[str, dict]) -> None:
    _atomic_write_json(path, {"tours": tours})
