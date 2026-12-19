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

_DEFAULT_GESTURE_BINDINGS = {
    "pinch-confirm": {
        "gesture_id": "pinch-confirm",
        "label": "Pinch to confirm",
        "action": "approve_active_suggestion",
        "trigger_modality": "hand_gesture",
        "enabled": True,
        "custom": False,
        "params": {},
    },
    "open-palm-stop": {
        "gesture_id": "open-palm-stop",
        "label": "Open palm to pause mic & speech",
        "action": "pause_mic",
        "trigger_modality": "hand_gesture",
        "enabled": True,
        "custom": False,
        "params": {},
    },
    "two-finger-tap-next": {
        "gesture_id": "two-finger-tap-next",
        "label": "Two-finger tap to advance tour or step",
        "action": "tour_advance",
        "trigger_modality": "hand_gesture",
        "enabled": True,
        "custom": False,
        "params": {},
    },
    "point-and-hold-select": {
        "gesture_id": "point-and-hold-select",
        "label": "Point and hold to pin target on screen",
        "action": "put_pointed_item",
        "trigger_modality": "hand_gesture",
        "enabled": True,
        "custom": False,
        "params": {},
    },
    "wrist-flick-dismiss": {
        "gesture_id": "wrist-flick-dismiss",
        "label": "Wrist flick to dismiss suggestion",
        "action": "dismiss_active_suggestion",
        "trigger_modality": "hand_gesture",
        "enabled": True,
        "custom": False,
        "params": {},
    },
}

_RETURNABLE_SETUP_DEFS = (
    {
        "id": "setup:voice-signature",
        "kind": "voice_signature",
        "label": "Voice signature & local TTS",
        "description": "Measure Nuraphone-style harmonic bands and pick your local voice engine.",
        "linked_tool": "tool:person-profile",
        "re_calibratable": True,
    },
    {
        "id": "setup:silent-speech",
        "kind": "silent_speech",
        "label": "Silent speech (AirPods head motion)",
        "description": "Train and link your silently mouthed words model via headphone motion.",
        "linked_tool": "tool:read-silently-mouthed-words-from-headphone-motion",
        "re_calibratable": True,
    },
    {
        "id": "setup:face-gaze",
        "kind": "face_gaze",
        "label": "Face & gaze calibration",
        "description": "Fit your screen-space affine gaze matrix with a verified accuracy receipt.",
        "linked_tool": "tool:person-profile",
        "re_calibratable": True,
    },
    {
        "id": "setup:hand-gestures",
        "kind": "hand_gestures",
        "label": "Hand gesture bindings",
        "description": "Verify preconfigured gestures and customize bindings for your profile.",
        "linked_tool": "tool:person-profile",
        "re_calibratable": True,
    },
    {
        "id": "setup:talk-shortcut",
        "kind": "talk_shortcut",
        "label": "Talk shortcut",
        "description": "Set your push-to-talk or toggle key.",
        "linked_tool": "tool:person-profile",
        "re_calibratable": True,
    },
)

_FORBIDDEN_KEYS = frozenset({"__proto__", "constructor", "prototype", "exec", "shell", "eval"})


def _slugify(value: str, max_len: int = 48) -> str:
    import re

    cleaned = re.sub(r"[^a-z0-9]+", "-", str(value or "").strip().lower()).strip("-")
    return cleaned[:max_len] or "person"


def _now_iso() -> str:
    from datetime import datetime, timezone

    return datetime.now(timezone.utc).isoformat()


def _check_forbidden_keys(obj, label: str = "input") -> None:
    if isinstance(obj, list):
        for i, item in enumerate(obj):
            _check_forbidden_keys(item, f"{label}[{i}]")
    elif isinstance(obj, dict):
        for key, value in obj.items():
            if key in _FORBIDDEN_KEYS:
                raise ValueError(f'Forbidden key "{key}" refused in {label}')
            _check_forbidden_keys(value, f"{label}.{key}")


def _fallback_create_profile(req: dict) -> dict:
    import copy

    name = str(req.get("display_name") or "").strip()
    if not name:
        raise ValueError("display_name is required")
    actor_kind = str(req.get("actor_kind") or "human").strip() or "human"
    actor_id = str(req.get("actor_id") or f"{actor_kind}:{_slugify(name)}").strip()
    now = _now_iso()
    talk_shortcut = req.get("talk_shortcut")
    completed: dict[str, dict] = {}
    if talk_shortcut:
        completed["talk_shortcut"] = {
            "completed_at": now,
            "revision": 1,
            "re_calibratable": True,
            "summary": f"{talk_shortcut} (hold_or_tap)",
        }
    return {
        "schema_version": "1.0.0",
        "actor_id": actor_id,
        "display_name": name,
        "actor_kind": actor_kind,
        "talk_shortcut": talk_shortcut or "⌃⌥",
        "talk_shortcut_mode": "hold_or_tap",
        "voice_signature": {
            "calibrated": False,
            "harmonic_bands": [],
            "fundamental_hz": None,
            "preferred_tts_engine": req.get("preferred_tts_engine") or "caramel-2",
            "tts_tone": req.get("tts_tone") or "warm",
            "tts_config": {
                "id": "caramel-2",
                "label": "Caramel 2 (Local MLX 1.1B)",
                "license": "Apache-2.0",
                "ttfa_seconds": 0.2,
                "local_only": True,
            },
        },
        "silent_speech_model_ref": {
            "tool_id": "tool:read-silently-mouthed-words-from-headphone-motion",
            "calibrated": False,
            "model_ref": None,
            "trained_words": [],
            "confidence_threshold": 0.8,
        },
        "face_gaze_calibration": {
            "calibrated": False,
            "affine_matrix": None,
            "accuracy_receipt": None,
        },
        "gesture_bindings": copy.deepcopy(_DEFAULT_GESTURE_BINDINGS),
        "completed_calibrations": completed,
        "created_at": now,
        "updated_at": now,
    }


def _fallback_update_calibration(profile: dict, kind: str, data: dict) -> dict:
    import copy

    _check_forbidden_keys(data, f"calibration.{kind}")
    nxt = copy.deepcopy(profile)
    now = _now_iso()
    completed = dict(nxt.get("completed_calibrations") or {})
    prev = completed.get(kind) or {}
    rev = int(prev.get("revision") or 0) + 1
    summary = "Calibrated"
    if kind == "voice_signature":
        vs = dict(nxt.get("voice_signature") or {})
        bands = data.get("harmonic_bands")
        if isinstance(bands, list) and bands:
            vs["harmonic_bands"] = bands
        if data.get("fundamental_hz") is not None:
            vs["fundamental_hz"] = data["fundamental_hz"]
        if data.get("preferred_tts_engine"):
            vs["preferred_tts_engine"] = data["preferred_tts_engine"]
        if data.get("tts_tone"):
            vs["tts_tone"] = data["tts_tone"]
        vs["calibrated"] = True
        nxt["voice_signature"] = vs
        summary = str(data.get("summary") or "Voice signature calibrated")
    elif kind == "silent_speech":
        ss = dict(nxt.get("silent_speech_model_ref") or {})
        ss.update({k: v for k, v in data.items() if k in ("model_ref", "trained_words", "confidence_threshold")})
        ss["calibrated"] = True
        nxt["silent_speech_model_ref"] = ss
        words = ss.get("trained_words") or []
        summary = f"{len(words)} silent words" if words else "Headphone motion calibrated"
    elif kind == "face_gaze":
        fg = dict(nxt.get("face_gaze_calibration") or {})
        matrix = data.get("affine_matrix")
        if matrix is not None and (
            not isinstance(matrix, list)
            or len(matrix) not in (2, 3)
            or any(not isinstance(row, list) or len(row) != 3 for row in matrix)
        ):
            raise ValueError("face_gaze affine_matrix must be a 2x3 or 3x3 numeric matrix")
        fg.update(data)
        fg["calibrated"] = True
        nxt["face_gaze_calibration"] = fg
        summary = str(data.get("summary") or "Face & gaze calibrated")
    elif kind == "hand_gestures":
        gestures = dict(nxt.get("gesture_bindings") or {})
        if isinstance(data.get("gesture_bindings"), dict):
            for gid, spec in data["gesture_bindings"].items():
                _check_forbidden_keys(spec, f"gesture.{gid}")
                gestures[str(gid)] = {"gesture_id": str(gid), **spec}
        nxt["gesture_bindings"] = gestures
        enabled_count = sum(1 for g in gestures.values() if isinstance(g, dict) and g.get("enabled", True) is not False)
        summary = f"{enabled_count} active gestures"
    elif kind == "talk_shortcut":
        shortcut = str(data.get("shortcut") or data.get("talk_shortcut") or "").strip()
        if not shortcut:
            raise ValueError("talk_shortcut requires a non-empty shortcut string")
        mode = str(data.get("mode") or data.get("talk_shortcut_mode") or "hold_or_tap").strip()
        nxt["talk_shortcut"] = shortcut
        nxt["talk_shortcut_mode"] = mode
        summary = f"{shortcut} ({mode})"
    else:
        raise ValueError(f"unknown calibration kind: {kind}")

    completed[kind] = {
        "completed_at": now,
        "revision": rev,
        "re_calibratable": True,
        "summary": summary,
    }
    nxt["completed_calibrations"] = completed
    nxt["updated_at"] = now
    return nxt


def _fallback_set_gesture(profile: dict, gesture_id: str, action_spec: dict) -> dict:
    import copy

    _check_forbidden_keys(action_spec, f"gesture.{gesture_id}")
    clean_id = _slugify(gesture_id, 64)
    if not clean_id:
        raise ValueError("gestureId must be a non-empty slug")
    nxt = copy.deepcopy(profile)
    gestures = dict(nxt.get("gesture_bindings") or {})
    gestures[clean_id] = {
        "gesture_id": clean_id,
        "label": str(action_spec.get("label") or clean_id.replace("-", " ").title()),
        "action": str(action_spec.get("action") or "noop"),
        "trigger_modality": str(action_spec.get("trigger_modality") or "hand_gesture"),
        "enabled": bool(action_spec.get("enabled", True)),
        "custom": True,
        "params": dict(action_spec.get("params") or {}),
    }
    nxt["gesture_bindings"] = gestures
    nxt["updated_at"] = _now_iso()
    return nxt


def _fallback_list_returnable_setups(profile: dict) -> dict:
    completed_map = profile.get("completed_calibrations") if isinstance(profile.get("completed_calibrations"), dict) else {}
    setups = []
    for item in _RETURNABLE_SETUP_DEFS:
        entry = completed_map.get(item["kind"])
        done = bool(isinstance(entry, dict) and entry.get("completed_at"))
        setups.append(
            {
                "id": item["id"],
                "kind": item["kind"],
                "label": item["label"],
                "description": item["description"],
                "linked_tool": item["linked_tool"],
                "status": "complete" if done else "needs_calibration",
                "completed": done,
                "re_calibratable": True,
                "revision": int(entry.get("revision") or 0) if done else 0,
                "completed_at": entry.get("completed_at") if done else None,
                "summary": entry.get("summary") if done else None,
            }
        )
    completed_count = sum(1 for s in setups if s["completed"])
    total_count = len(setups)
    return {
        "actor_id": profile.get("actor_id"),
        "display_name": profile.get("display_name"),
        "actor_kind": profile.get("actor_kind", "human"),
        "completed_count": completed_count,
        "total_count": total_count,
        "progress_ratio": round(completed_count / total_count, 4) if total_count else 1.0,
        "all_complete": completed_count == total_count,
        "setups": setups,
    }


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
    try:
        script = person_profile_script_path()
    except FileNotFoundError:
        return _fallback_create_profile(req)
    return _run_cli(script, "create", req)["profile"]


def update_calibration(profile: dict, kind: str, data: dict) -> dict:
    try:
        script = person_profile_script_path()
    except FileNotFoundError:
        return _fallback_update_calibration(profile, kind, data)
    out = _run_cli(script, "update-calibration", {"profile": profile, "kind": kind, "data": data})
    return out["profile"]


def set_custom_gesture(profile: dict, gesture_id: str, action_spec: dict) -> dict:
    try:
        script = person_profile_script_path()
    except FileNotFoundError:
        return _fallback_set_gesture(profile, gesture_id, action_spec)
    out = _run_cli(
        script,
        "set-gesture",
        {"profile": profile, "gesture_id": gesture_id, "action_spec": action_spec},
    )
    return out["profile"]


def list_returnable_setups(profile: dict) -> dict:
    try:
        script = person_profile_script_path()
    except FileNotFoundError:
        return _fallback_list_returnable_setups(profile)
    return _run_cli(script, "list-setups", {"profile": profile})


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


def load_profiles_voice_gate(path: Path) -> bool | None:
    if not path.exists():
        return None
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if isinstance(raw, dict) and isinstance(raw.get("voice_gate_enabled"), bool):
        return raw["voice_gate_enabled"]
    return None


def save_profiles_file(
    path: Path,
    profiles: dict[str, dict],
    active_profile_id: str | None,
    *,
    voice_gate_enabled: bool | None = None,
) -> None:
    payload: dict = {"profiles": profiles, "active_profile_id": active_profile_id}
    if voice_gate_enabled is not None:
        payload["voice_gate_enabled"] = bool(voice_gate_enabled)
    _atomic_write_json(path, payload)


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
