"""Thin glue loading canonical UI element table from tools/read-what-is-on-screen."""

from __future__ import annotations

import sys

from ._budag import load_tool_file

_mod = load_tool_file(
    "read-what-is-on-screen",
    "do-work/elements.py",
    alias=__name__,
    voice_turn_cache_key="elements",
)
sys.modules[__name__] = _mod
