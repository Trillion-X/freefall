"""Value types of the screen-capture tool: a display's geometry, one captured frame, and the clock it reads."""

from __future__ import annotations

import base64
from dataclasses import dataclass, field
from typing import Any, Protocol


class Clock(Protocol):
    """Anything with now(): seconds on a clock the caller owns (a session clock, a test clock)."""

    def now(self) -> float: ...


@dataclass
class DisplayGeometry:
    """Where a captured display sits in global screen space.

    The main display starts at (0, 0) and Y grows downward. Geometry is in
    Quartz points on macOS and physical pixels on Windows (scale 1).
    """

    display_id: int
    x: float
    y: float
    width_pt: float
    height_pt: float
    scale: float = 2.0  # backing pixels per point (Retina = 2)
    is_main: bool = True


@dataclass
class Frame:
    """One captured, downscaled, JPEG-encoded screen frame."""

    jpeg: bytes
    width: int  # screenshot pixel space (<= the long edge the caller asked for)
    height: int
    t: float  # clock seconds at capture
    seq: int = 0
    display: DisplayGeometry | None = None
    changed: bool = True  # passed the change gate
    diff: float = 0.0  # change score vs previous kept frame (0..255)
    label: str = ""
    meta: dict[str, Any] = field(default_factory=dict)

    @property
    def mime(self) -> str:
        return "image/jpeg"

    def b64(self) -> str:
        return base64.b64encode(self.jpeg).decode("ascii")

    def data_url(self) -> str:
        return f"data:image/jpeg;base64,{self.b64()}"
