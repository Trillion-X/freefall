"""Thin glue loading canonical frame-privacy guard from tools/gate-telemetry-by-privacy."""

from __future__ import annotations

import sys

from ._budag import load_tool_file

_mod = load_tool_file(
    "gate-telemetry-by-privacy",
    "do-work/privacy.py",
    alias=__name__,
    voice_turn_cache_key="privacy",
)
sys.modules[__name__] = _mod
