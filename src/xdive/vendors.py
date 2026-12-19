"""Thin glue loading canonical vendor routing table from tools/route-model-calls."""

from __future__ import annotations

import importlib
import sys
from pathlib import Path

from ._budag import ensure_tool_path

ensure_tool_path("route-model-calls", "src")
_mod = importlib.import_module("vendors")
_local_vendors = Path(__file__).resolve().parent / "vendors.json"
if _local_vendors.is_file() and hasattr(_mod, "configure_vendors_file"):
    _mod.configure_vendors_file(_local_vendors)
sys.modules[__name__] = _mod
