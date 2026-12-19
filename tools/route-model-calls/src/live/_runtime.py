"""Host runtime hooks for canonical realtime live model streaming sessions.

Provides standalone, brand-free defaults so every module in `tools/route-model-calls/src/live/`
works out of the box without any host application dependency. A host application may call
`configure(...)` once on startup to bind its own command parser, marks/draw verbs, speech-speed
handler, stop-phrase detector, provider dispatcher, or assistant label.
"""

from __future__ import annotations

import asyncio
import os
import sys
from contextlib import asynccontextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

_SRC_DIR = str(Path(__file__).resolve().parents[1])
if _SRC_DIR not in sys.path:
    sys.path.insert(0, _SRC_DIR)

from providers import _runtime as providers_runtime  # noqa: E402

_TOOL_DIR = Path(__file__).resolve().parents[2]


@dataclass
class DefaultQuestion:
    name: str
    kind: str = "predicate"
    instructions: str = ""
    choices: tuple[str, ...] = ()
    schema: dict[str, Any] | None = None


@dataclass
class DefaultCommand:
    verb: str
    args: dict[str, Any] = field(default_factory=dict)
    raw: str = ""
    index: int = 0


@dataclass
class DefaultRejected:
    raw: str
    reason: str
    index: int = 0


DEFAULT_POINTER = frozenset({"move", "click", "double", "drag", "scroll", "inspect", "copy"})
DEFAULT_VERB_ALIASES: dict[str, str] = {
    "doubleclick": "double",
    "double_click": "double",
    "dblclick": "double",
    "rightclick": "click",
    "right_click": "click",
    "mouse_move": "move",
    "hover": "move",
    "key": "press",
    "hotkey": "press",
    "keypress": "press",
    "sleep": "wait",
}
DEFAULT_DRAW_VERBS = frozenset({
    "point", "circle", "arrow", "highlight", "clear",
    "box", "ellipse", "line", "stroke", "step", "label", "card",
    "text", "pen", "marker", "erase", "answer", "ink",
})
DEFAULT_GRID = 1000
DEFAULT_NORM1000 = "norm1000"


def _default_split_spec(spec: str) -> tuple[str, str]:
    vendor, sep, rest = (spec or "").partition(":")
    if not sep:
        return vendor.strip().lower(), ""
    return vendor.strip().lower(), rest.strip()


def _default_is_stop(text: str) -> bool:
    words = " ".join((text or "").strip().lower().strip(".!?,;").split())
    return words in {"stop", "cancel", "halt", "abort", "never mind", "nevermind"}


def _default_parse_line(line: str, *, width: int | None = None, height: int | None = None, elements: Any = None) -> Any:
    raw = (line or "").strip()
    if not raw:
        return None
    parts = raw.split(None, 1)
    verb = DEFAULT_VERB_ALIASES.get(parts[0].lower(), parts[0].lower())
    return DefaultCommand(verb=verb, args={"rest": parts[1] if len(parts) > 1 else ""}, raw=raw)


def _default_coordinate_space(provider: Any) -> str:
    return providers_runtime.model_space(getattr(provider, "model", ""))


def _default_grid_to_frame(cmd: Any, width: int, height: int) -> Any:
    return cmd


def _default_get_provider(spec: str, config: Any) -> Any:
    raise RuntimeError(f"no provider factory configured for {spec!r}; call live._runtime.configure(get_provider=...)")


_STATE: dict[str, Any] = {
    "assistant_name": "the assistant",
    "log_prefix": "[live]",
    "note_prefix": "[Assistant note]",
    "tools_root": lambda: _TOOL_DIR.parent,
    "registry_env_vars": ("TOOL_REGISTRY_DIR",),
    "draw_verbs": DEFAULT_DRAW_VERBS,
    "speech_speed_heard": None,
    "is_stop": _default_is_stop,
    "parse_line": _default_parse_line,
    "command_cls": DefaultCommand,
    "rejected_cls": DefaultRejected,
    "pointer_verbs": DEFAULT_POINTER,
    "verb_aliases": DEFAULT_VERB_ALIASES,
    "grid": DEFAULT_GRID,
    "norm1000": DEFAULT_NORM1000,
    "coordinate_space": _default_coordinate_space,
    "grid_to_frame": _default_grid_to_frame,
    "question_cls": DefaultQuestion,
    "get_provider": _default_get_provider,
    "split_spec": _default_split_spec,
    "ws_proxy": providers_runtime.ws_proxy,
    "redact": providers_runtime.redact,
}


def configure(**kwargs: Any) -> None:
    """Bind host-specific hooks for live streaming sessions."""
    for key, value in kwargs.items():
        if key not in _STATE:
            raise KeyError(f"unknown live runtime hook: {key!r}")
        _STATE[key] = value


def get(key: str) -> Any:
    return _STATE[key]


def tools_root() -> Path:
    fn: Callable[[], Path] = _STATE["tools_root"]
    return Path(fn())


def registry_tools_dir() -> Path | None:
    for name in _STATE["registry_env_vars"]:
        val = os.environ.get(name)
        if val:
            return Path(val) / "tools"
    return None


@asynccontextmanager
async def timeout_ctx(seconds: float):
    timeout_fn = getattr(asyncio, "timeout", None)
    if timeout_fn is not None:
        async with timeout_fn(seconds):
            yield
        return
    loop = asyncio.get_running_loop()
    task = asyncio.current_task(loop)
    timed_out = False

    def _cancel() -> None:
        nonlocal timed_out
        timed_out = True
        if task is not None:
            task.cancel()

    handle = loop.call_later(seconds, _cancel)
    try:
        yield
    except asyncio.CancelledError:
        if timed_out:
            raise TimeoutError from None
        raise
    finally:
        handle.cancel()
