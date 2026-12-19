"""Thin glue loading canonical event store from tools/keep-a-step-log."""

from __future__ import annotations

import sys

from .._budag import load_tool_file

_mod = load_tool_file("keep-a-step-log", "do-work/event_store.py", alias=__name__, add_parent_to_path=True)
sys.modules[__name__] = _mod
