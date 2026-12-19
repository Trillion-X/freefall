"""Thin glue loading canonical instant intent matcher from tools/route-model-calls."""

from __future__ import annotations

import importlib
import sys

from ._budag import ensure_tool_path
from .act import keys as _act_keys
from . import platforms as _platforms

ensure_tool_path("route-model-calls", "src")
_mod = importlib.import_module("instant")
_mod.parse_combo = _act_keys.parse_combo
_mod.resolve_platform = _platforms.resolve_platform
sys.modules[__name__] = _mod
