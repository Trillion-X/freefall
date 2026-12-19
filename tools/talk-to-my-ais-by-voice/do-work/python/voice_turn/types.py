"""Canonical screen frame, display, and model tool-spec types loaded from sibling tools."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from . import _runtime

_capture = _runtime.sibling_pkg("capture-the-screen", "capture_the_screen.types")
Clock = _capture.Clock
DisplayGeometry = _capture.DisplayGeometry
Frame = _capture.Frame


@dataclass
class ToolSpec:
    """Optional function/tool description passed to model providers."""

    name: str
    description: str
    parameters: dict[str, Any] = field(default_factory=dict)


__all__ = ["Clock", "DisplayGeometry", "Frame", "ToolSpec"]
