"""Freefall's glue for the cursor & pointer tool: the tool is tools/share-cursors-between-people-and-computers
(a copy of the registry tool; its code lives in the registry, and this copy is kept in step by
tool:offer-changes-between-a-copied-tool-and-its-source).

This package adds no cursor or pointer capability of its own: it puts the canonical tool's do-work folder on
the import path, re-exports its modules (`rows`, `fingers`, `sync`, `point`), and binds xdive's `Config` and
privacy guard to `point.resolve_pointer_url` / `point.create_pointer`.
"""

from __future__ import annotations

import os
import sys
from collections.abc import Callable
from pathlib import Path

from ..config import Config
from ..tools_root import root

_TOOL_NAME = "share-cursors-between-people-and-computers"


def _resolve_do_work() -> Path:
    candidates: list[Path] = []
    env_reg = os.environ.get("FREEFALL_TOOL_REGISTRY")
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / _TOOL_NAME / "do-work")
    candidates.append(root() / _TOOL_NAME / "do-work")
    for path in candidates:
        if path.is_dir():
            return path.resolve()
    return candidates[-1]


_DO_WORK = _resolve_do_work()
if str(_DO_WORK) not in sys.path:
    sys.path.insert(0, str(_DO_WORK))

import fingers  # noqa: E402  the tool's camera tracker
import point  # noqa: E402  the tool's generic pointer lane (dexter, gestures, wire)
import rows  # noqa: E402  the tool's row store (cursor rows)
import sync  # noqa: E402  the tool's sender and receiver
from point import (  # noqa: E402
    DexterPointer,
    Gesture,
    Lane,
    Pointer,
    PointerError,
    PointResult,
    Rect,
    WireError,
    check_url,
    classify,
    cleartext_remote,
    create_pointer,
    decode,
    probe,
    resolve_pointer_url,
)


def pointer_url(spec: str, cfg: Config) -> str:
    """Resolve and validate a pointer spec against xdive's Config."""
    return resolve_pointer_url(
        spec,
        default_url=cfg.dexter_url,
        allow_cleartext=cfg.dexter_allow_cleartext,
        url_env_hint="FREEFALL_DEXTER_URL",
        cleartext_env_hint="FREEFALL_DEXTER_ALLOW_CLEARTEXT",
    )


def guard_for(cfg: Config) -> Callable[[bytes], None] | None:
    """privacy.check against cfg.pointer_guard_box, or None when unset."""
    if not cfg.pointer_guard_box:
        return None
    try:
        x0, y0, x1, y1 = (int(v) for v in cfg.pointer_guard_box.split(","))
    except ValueError as exc:
        raise PointerError("pointer_guard_box must be x0,y0,x1,y1") from exc
    from ..privacy import check

    return lambda jpeg: check(jpeg, (x0, y0, x1, y1))


def get_pointer(spec: str, cfg: Config) -> Pointer | None:
    """Construct the canonical Pointer for xdive's Config, or None when disabled."""
    if not spec or spec.strip().lower() in ("off", "none"):
        return None
    from .. import __version__

    return create_pointer(
        spec,
        default_url=cfg.dexter_url,
        allow_cleartext=cfg.dexter_allow_cleartext,
        key=cfg.api_key("dexter"),
        max_seconds=cfg.pointer_max_seconds,
        max_presses=cfg.pointer_max_presses,
        guard=guard_for(cfg),
        package_version=f"freefall-{__version__}",
        url_env_hint="FREEFALL_DEXTER_URL",
        cleartext_env_hint="FREEFALL_DEXTER_ALLOW_CLEARTEXT",
    )


__all__ = [
    "DexterPointer",
    "Gesture",
    "Lane",
    "PointResult",
    "Pointer",
    "PointerError",
    "Rect",
    "WireError",
    "check_url",
    "classify",
    "cleartext_remote",
    "decode",
    "fingers",
    "get_pointer",
    "guard_for",
    "point",
    "pointer_url",
    "probe",
    "rows",
    "sync",
]
