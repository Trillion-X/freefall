"""Thin glue loading canonical room Q&A from tools/serve-a-page-on-this-computer-with-a-token."""

from __future__ import annotations

import sys

from .._budag import load_tool_file

_mod = load_tool_file(
    "serve-a-page-on-this-computer-with-a-token",
    "do-work/room_ask.py",
    alias=__name__,
    add_parent_to_path=True,
)
sys.modules[__name__] = _mod
