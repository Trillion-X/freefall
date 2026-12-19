"""Thin glue loading canonical routines from tools/run-work-later-or-on-a-repeat."""

from __future__ import annotations

import sys

from .._budag import load_tool_file
from ..commands import Command, MUTATING, parse_line, quote
from ..clock import ActionTiming
from ..elements import ACTIONABLE, element_dialog, element_name
from ..redact import redact
from ..safety import gate as _gate

_mod = load_tool_file(
    "run-work-later-or-on-a-repeat",
    "do-work/python/routines.py",
    alias=__name__,
    voice_turn_cache_key="routines",
)


def _recoverable(error: str, mode: str) -> bool:
    from ..server.dispatch import recoverable

    return recoverable(error, mode)


def _run_result(*args, **kwargs):
    from ..brain.loop import RunResult

    return RunResult(*args, **kwargs)


_hooks = {
    "actionable": ACTIONABLE,
    "mutating": MUTATING,
    "sensitive_field": _gate.SENSITIVE_FIELD,
    "redact": redact,
    "element_name": element_name,
    "element_dialog": element_dialog,
    "quote": quote,
    "fast_name_ok": _gate.fast_name_ok,
    "command_cls": Command,
    "parse_line": parse_line,
    "run_result_cls": _run_result,
    "action_timing_cls": ActionTiming,
    "recoverable": _recoverable,
}
for _hook_name, _attr in (
    ("readings", "readings"),
    ("fast_field", "fast_field"),
    ("command_element", "command_element"),
):
    _fn = getattr(_gate, _attr, None) or getattr(_gate, f"_{_attr}", None)
    if callable(_fn):
        _hooks[_hook_name] = _fn

_mod.configure(**_hooks)
sys.modules[__name__] = _mod
