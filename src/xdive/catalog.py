"""Thin glue loading canonical model catalog from tools/route-model-calls."""

from __future__ import annotations

import importlib
import sys

from ._budag import ensure_tool_path

ensure_tool_path("route-model-calls", "src")
_mod = importlib.import_module("catalog")
sys.modules[__name__] = _mod
