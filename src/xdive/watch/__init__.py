"""Thin glue loading canonical Watch controller from tools/keep-a-step-log."""

from __future__ import annotations

from .._budag import load_tool_file
from . import progress, server, store

_mod = load_tool_file(
    "keep-a-step-log",
    "do-work/watch_controller.py",
    module_name="xdive_canonical_watch_controller",
    voice_turn_cache_key="watch_controller",
    add_parent_to_path=True,
)

SILENT_AFTER_S = _mod.SILENT_AFTER_S
TICK_S = _mod.TICK_S
FAILED_WORDS = _mod.FAILED_WORDS
Emit = _mod.Emit


class Watch(_mod.Watch):
    def __init__(self, data_dir, say=None):
        super().__init__(
            data_dir,
            say=say,
            start_server=lambda st, dd: server.start(
                st, dd, port_env="XDIVE_WATCH_PORT", is_progress_on=progress.is_on
            ),
        )


__all__ = ["Watch", "SILENT_AFTER_S", "TICK_S", "FAILED_WORDS", "Emit", "progress", "server", "store"]
