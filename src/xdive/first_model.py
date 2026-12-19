"""Thin glue loading canonical first-model picker from tools/route-model-calls."""

from __future__ import annotations

import importlib
import sys

from ._budag import ensure_tool_path

ensure_tool_path("route-model-calls", "src")
_mod = importlib.import_module("first_model")
sys.modules[__name__] = _mod
