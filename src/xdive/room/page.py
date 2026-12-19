"""Thin glue loading canonical room page renderer from tools/serve-a-page-on-this-computer-with-a-token."""

from __future__ import annotations

from pathlib import Path

from .._budag import load_tool_file
from .step_log import StepLog

_mod = load_tool_file(
    "serve-a-page-on-this-computer-with-a-token",
    "do-work/room_page.py",
    module_name="xdive_canonical_room_page",
    add_parent_to_path=True,
)

LIVE_COMMENTS = _mod.LIVE_COMMENTS
STYLE = _mod.STYLE


def _read_steps(data_dir: str | Path) -> list[dict]:
    return StepLog(data_dir).read()


def build(data_dir: str | Path, token: str, steps=None, comments=None) -> str:
    return _mod.build(
        data_dir,
        token,
        steps=steps,
        step_reader=_read_steps,
        comments=comments,
        serve_hint="xdive room serve",
    )


def render(data_dir: str | Path) -> Path:
    return _mod.render(data_dir, step_reader=_read_steps, serve_hint="xdive room serve")
