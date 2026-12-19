"""Thin glue loading canonical room HTTP server from tools/serve-a-page-on-this-computer-with-a-token."""

from __future__ import annotations

from .._budag import load_tool_file
from .comments import keep_comment
from .step_log import StepLog

_mod = load_tool_file(
    "serve-a-page-on-this-computer-with-a-token",
    "do-work/room_serve.py",
    module_name="xdive_canonical_room_serve",
    add_parent_to_path=True,
)


def serve(data_dir, port: int = 8768) -> None:
    _mod.serve(
        data_dir,
        port,
        step_reader=lambda dd: StepLog(dd).read(),
        keep_fn=keep_comment,
    )
