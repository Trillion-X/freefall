"""Thin glue loading canonical tools/operate-a-computer-screen into xdive.act.

All OS input, coordinate mapping, key normalization, focus, accessibility, and
interrupt-monitoring code lives in tools/operate-a-computer-screen/do-work/.
Only agent_cursor.py (aligned with tools/agent-cursor) stays beside this loader.
"""

from __future__ import annotations

import importlib
import sys

from ..tools_root import root as _tools_root

_TOOL_DO_WORK = str(_tools_root() / "operate-a-computer-screen" / "do-work")
if _TOOL_DO_WORK not in sys.path:
    sys.path.insert(0, _TOOL_DO_WORK)

import operate_a_computer_screen as _pkg  # noqa: E402

_BaseExecutor = _pkg.executor.Executor


class _XdiveExecutor(_BaseExecutor):
    """Binds xdive's default KillSwitch and agent cursor name to canonical Executor."""

    def __init__(self, backend, clock=None, killswitch=None, live: bool = False, cursor=None, steps=None, **kw):
        if killswitch is None:
            from ..safety import KillSwitch

            killswitch = KillSwitch()
        kw.setdefault("agent", "xdive")
        kw.setdefault("client_label", "Freefall app client")
        super().__init__(backend, clock, killswitch, live=live, cursor=cursor, steps=steps, **kw)


_pkg.executor.Executor = _XdiveExecutor  # type: ignore[misc]
_pkg.Executor = _XdiveExecutor  # type: ignore[misc]

_SUBMODULES = (
    "_win32",
    "ax",
    "backend",
    "events",
    "executor",
    "focus",
    "interrupt",
    "keys",
    "mapping",
    "quartz",
    "windows",
)

for _name in _SUBMODULES:
    _mod = getattr(_pkg, _name)
    globals()[_name] = _mod
    sys.modules[f"{__name__}.{_name}"] = _mod


def __getattr__(name: str):
    if name == "interrupt_win":
        mod = importlib.import_module("operate_a_computer_screen.interrupt_win")
        globals()[name] = mod
        sys.modules[f"{__name__}.{name}"] = mod
        return mod
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")
