"""Loads a function module of the voice-local-server tool (tools/voice-local-server/do-work), copied from the tool registry.

Loads sibling voice-local-server tool modules lazily. The path is read when first used, never at import, so a brain
without the tool still starts (the speaking calls then fail with the reason, as before).
"""

from __future__ import annotations

import importlib.util
import sys
from functools import cache
from types import ModuleType

from . import _runtime

TOOL = _runtime.tools_root() / "voice-local-server"


@cache
def load(name: str) -> ModuleType:
    tool_dir = _runtime.tools_root() / "voice-local-server"
    spec = importlib.util.spec_from_file_location(f"live_audio_voice_{name}", tool_dir / "do-work" / f"{name}.py")
    loaded = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = loaded  # a dataclass in the module resolves its own module by name
    spec.loader.exec_module(loaded)
    return loaded
