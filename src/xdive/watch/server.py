"""Thin glue loading canonical watch server from tools/serve-a-page-on-this-computer-with-a-token."""

from __future__ import annotations

import sys

from .._budag import load_tool_file

_mod = load_tool_file(
    "serve-a-page-on-this-computer-with-a-token",
    "do-work/watch_server.py",
    alias=__name__,
    add_parent_to_path=True,
)
_mod.PORT_ENV = "XDIVE_WATCH_PORT"
sys.modules[__name__] = _mod
