"""Live mode: one always-on realtime session (voice + screen) that acts
through Freefall line commands. See the Live mode section of the README."""

from __future__ import annotations

import importlib
import importlib.util
import os
import sys
from functools import cache
from pathlib import Path
from types import ModuleType

from .. import tools_root
from ..config import split_spec
from ..vendors import live_default, live_modules
from .agent import LIVE_PROMPT, TOOLS, LiveAgent
from .base import PER_MINUTE, PRICES, LiveBackend, LiveEvent, Usage
from .resolve import Found, ProviderGrounder, Resolver, match_ax

_ACTOR_TOOL = "actor-rows-from-ai-sessions"
_LOCAL_ACTORS_REL = Path("do-work") / "local_actors.py"


@cache
def local_actors_module() -> ModuleType:
    """Load canonical `tools/actor-rows-from-ai-sessions/do-work/local_actors.py`."""
    candidates: list[Path] = []
    env_reg = os.environ.get("FREEFALL_TOOL_REGISTRY")
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / _ACTOR_TOOL / _LOCAL_ACTORS_REL)
    candidates.append(tools_root.root() / _ACTOR_TOOL / _LOCAL_ACTORS_REL)
    for path in candidates:
        if path.is_file():
            spec = importlib.util.spec_from_file_location("xdive_canonical_local_actors", path.resolve())
            if spec is None or spec.loader is None:
                continue
            mod = importlib.util.module_from_spec(spec)
            sys.modules[spec.name] = mod  # dataclasses resolve their owning module by name
            try:
                spec.loader.exec_module(mod)
            except Exception:
                sys.modules.pop(spec.name, None)
                raise
            return mod
    searched = ", ".join(str(c) for c in candidates)
    raise FileNotFoundError(f"canonical {_ACTOR_TOOL}/{_LOCAL_ACTORS_REL} not found in: {searched}")


_local_actors = local_actors_module()
LiveActor = _local_actors.LiveActor
LiveActorRegistry = _local_actors.LiveActorRegistry
ProcessInfo = _local_actors.ProcessInfo
normalize_provider = _local_actors.normalize_provider
safe_actor_filename = _local_actors.safe_actor_filename
verify_steering_envelope = _local_actors.verify_steering_envelope

__all__ = [
    "LIVE_PROMPT",
    "TOOLS",
    "LiveAgent",
    "LiveActor",
    "LiveActorRegistry",
    "ProcessInfo",
    "local_actors_module",
    "normalize_provider",
    "safe_actor_filename",
    "verify_steering_envelope",
    "LiveBackend",
    "LiveEvent",
    "Usage",
    "PRICES",
    "PER_MINUTE",
    "Found",
    "ProviderGrounder",
    "Resolver",
    "match_ax",
    "make_backend",
    "fallbacks",
    "DEFAULT_LIVE",
]

DEFAULT_LIVE = live_default()  # vendors.json: the row with live_default_model
LIVE_VENDORS = live_modules()  # alias -> module, from src/xdive/vendors.json (V9 sweep)


def make_backend(spec: str | None, config, **kw) -> LiveBackend:
    vendor, model = split_spec(spec or DEFAULT_LIVE)
    mod = LIVE_VENDORS.get(vendor)
    if mod is None:
        raise ValueError(f"unknown live provider {vendor!r}; known: {', '.join(sorted(LIVE_VENDORS))}")
    module = importlib.import_module(f"{__name__}.{mod}")
    return module.create(model, config, **kw)


# When the chosen Live model cannot connect (quota, model not served), the
# brain tries the next one from the same company and protocol family. Never
# another company: the app named this one to the user before Live started.
FALLBACKS: dict[tuple[str, str], tuple[str, ...]] = {
    ("gemini", "gemini-live-1"): ("gemini-live:gemini-4-live",),
    ("interactions", "gemini-live-duplex-1"): ("gemini-live:gemini-live-1", "gemini-live:gemini-4-live"),
}


def fallbacks(spec: str | None) -> tuple[str, ...]:
    """Specs to try, in order, after `spec` fails to connect."""
    vendor, model = split_spec(spec or DEFAULT_LIVE)
    return FALLBACKS.get((LIVE_VENDORS.get(vendor, ""), model), ())
