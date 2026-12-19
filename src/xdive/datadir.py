"""Thin glue loading canonical data-dir layout reporting from tools/settings."""

from __future__ import annotations

import sys
from pathlib import Path

from ._budag import load_tool_file

_mod = load_tool_file("settings", "do-work/datadir.py", alias=__name__)
_orig_stores = _mod.stores
_orig_report = _mod.report


def _xdive_stores(data_dir: str | Path, *, cli_name: str = "xdive"):
    return _orig_stores(data_dir, cli_name=cli_name)


def _xdive_report(data_dir: str | Path, *, cli_name: str = "xdive"):
    return _orig_report(data_dir, cli_name=cli_name)


_mod.stores = _xdive_stores
_mod.report = _xdive_report
sys.modules[__name__] = _mod
