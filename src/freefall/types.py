"""Shared value types used across providers, deciders, capture and the brain.

Kept dependency-free so every module (and every provider adapter) can import it.
"""

from __future__ import annotations

import sys
from dataclasses import dataclass, field
from typing import Any, Literal


@dataclass
class Message:
    """One chat message. `content` is plain text; images travel separately."""

    role: Literal["system", "user", "assistant"]
    content: str


# DisplayGeometry and Frame are the capture tool's own types (tools/capture-the-screen, copied into this project).
# Re-exported here so every module that imports them from freefall.types keeps working.
from .tools_root import root as _tools_root  # noqa: E402

_CAPTURE_TOOL = str(_tools_root() / "capture-the-screen" / "do-work")
if _CAPTURE_TOOL not in sys.path:
    sys.path.insert(0, _CAPTURE_TOOL)
from capture_the_screen.types import DisplayGeometry, Frame  # noqa: E402

@dataclass
class ToolSpec:
    """Optional function/tool description. The MVP drives models with the
    line-command grammar, so most adapters ignore tools."""

    name: str
    description: str
    parameters: dict[str, Any] = field(default_factory=dict)
