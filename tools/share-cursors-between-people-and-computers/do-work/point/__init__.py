"""Pointer lanes: a fast model that does the mouse work for one instruction.

The planner (any provider) writes `point "Click the Search button"`. The caller
hands the instruction to the configured pointer, which watches the target app's
frames and returns ordinary command lines (move, click, double, drag, scroll).
Each line goes through the safety gate and the client like any other.

    pointer = ""                          off (default)
    pointer = "dexter"                    dexter-server at configured default URL
    pointer = "dexter:ws://host:8765/ws"  dexter-server at that URL
"""

from __future__ import annotations

from collections.abc import Awaitable, Callable
from typing import Protocol

from . import dexter, gestures, wire
from .dexter import (
    DexterPointer,
    PointerError,
    PointResult,
    check_url,
    cleartext_remote,
    is_loopback,
    lit_bbox,
    probe,
    ws_proxy,
)
from .gestures import Gesture, Lane, classify, presses_twice, to_px
from .wire import Rect, WireError, decode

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
    "create_pointer",
    "decode",
    "dexter",
    "gestures",
    "is_loopback",
    "lit_bbox",
    "presses_twice",
    "probe",
    "resolve_pointer_url",
    "split_spec",
    "to_px",
    "wire",
    "ws_proxy",
]


class Pointer(Protocol):
    name: str

    async def point(
        self,
        instruction: str,
        *,
        frames,
        dispatch: Callable[[str], Awaitable[bool]],
        should_stop: Callable[[], bool] = ...,
    ) -> PointResult: ...


def split_spec(spec: str) -> tuple[str, str]:
    """`"dexter:ws://host:8765/ws"` -> `("dexter", "ws://host:8765/ws")`."""
    vendor, sep, rest = spec.partition(":")
    if not sep:
        return vendor.strip().lower(), ""
    return vendor.strip().lower(), rest.strip()


def resolve_pointer_url(
    spec: str,
    *,
    default_url: str = "",
    allow_cleartext: bool = False,
    url_env_hint: str = "DEXTER_URL",
    cleartext_env_hint: str = "DEXTER_ALLOW_CLEARTEXT",
) -> str:
    """Validate and resolve a pointer lane spec to a dexter-server WebSocket URL."""
    vendor, rest = split_spec(spec)
    if vendor != "dexter":
        raise PointerError(f"unknown pointer {spec!r} (use dexter or dexter:ws://host:port/ws)")
    url = rest or default_url
    if not url:
        raise PointerError(f"pointer dexter needs {url_env_hint} (for example ws://127.0.0.1:8770/ws)")
    check_url(url)
    if cleartext_remote(url) and not allow_cleartext:
        raise PointerError(
            f"{url} would send app frames to another host unencrypted. Use wss:// or an SSH tunnel to a "
            f"127.0.0.1 port, or set {cleartext_env_hint}=1 on a network you trust"
        )
    return url


def create_pointer(
    spec: str,
    *,
    default_url: str = "",
    allow_cleartext: bool = False,
    key: str | None = None,
    max_seconds: float = 20.0,
    max_presses: int = 2,
    guard: Callable[[bytes], None] | None = None,
    package_version: str = "pointer-client",
    url_env_hint: str = "DEXTER_URL",
    cleartext_env_hint: str = "DEXTER_ALLOW_CLEARTEXT",
) -> Pointer | None:
    """Construct a Pointer instance for `spec`, or None when disabled."""
    if not spec or spec.strip().lower() in ("off", "none"):
        return None
    url = resolve_pointer_url(
        spec,
        default_url=default_url,
        allow_cleartext=allow_cleartext,
        url_env_hint=url_env_hint,
        cleartext_env_hint=cleartext_env_hint,
    )
    return DexterPointer(
        url,
        key=key,
        max_seconds=max_seconds,
        max_presses=max_presses,
        guard=guard,
        package_version=package_version,
    )
