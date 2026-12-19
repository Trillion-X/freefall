"""Thin glue loading canonical planner brain from tools/talk-to-my-ais-by-voice."""

from __future__ import annotations

import importlib
import sys

from .._budag import ensure_voice_turn

ensure_voice_turn()
_pkg = importlib.import_module("voice_turn.brain")
for _name in ("loop", "prompt", "stream_guard"):
    _sub = importlib.import_module(f"voice_turn.brain.{_name}")
    globals()[_name] = _sub
    sys.modules[f"{__name__}.{_name}"] = _sub

for _sym in getattr(_pkg, "__all__", ()):
    globals()[_sym] = getattr(_pkg, _sym)

__all__ = list(getattr(_pkg, "__all__", ()))
