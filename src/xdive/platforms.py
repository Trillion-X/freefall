"""Thin glue loading canonical platform detection from tools/settings."""

from __future__ import annotations

import sys

from ._budag import load_tool_file

_mod = load_tool_file(
    "settings",
    "do-work/platforms.py",
    alias=__name__,
    voice_turn_cache_key="platforms",
)
sys.modules[__name__] = _mod
