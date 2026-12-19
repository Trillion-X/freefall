"""Thin glue loading canonical per-app notes from tools/read-what-is-on-screen."""

from __future__ import annotations

import sys

from ._budag import load_tool_file

_mod = load_tool_file(
    "read-what-is-on-screen",
    "do-work/app_notes.py",
    alias=__name__,
    voice_turn_cache_key="app_notes",
)
sys.modules[__name__] = _mod
