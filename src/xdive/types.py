"""Shared value types used across providers, deciders, capture and the brain.

Kept dependency-free so every module (and every provider adapter) can import it.
"""

from __future__ import annotations

import os
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Literal


@dataclass
class Message:
    """One chat message. `content` is plain text; images travel separately."""

    role: Literal["system", "user", "assistant"]
    content: str


# DisplayGeometry and Frame are the capture tool's own types (tools/capture-the-screen, staged from registry).
# Re-exported here so every module that imports them from xdive.types keeps working.
from .tools_root import root as _tools_root  # noqa: E402


def _capture_do_work() -> Path:
    env_reg = os.environ.get("FREEFALL_TOOL_REGISTRY")
    bundled = _tools_root() / "capture-the-screen"
    candidates: list[Path] = []
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / "capture-the-screen")
    candidates.append(bundled)
    if not env_reg:
        candidates.append(Path.home() / "dev" / "tool-registry" / "tools" / "capture-the-screen")
    for root in candidates:
        if (root / "do-work" / "capture_the_screen" / "policy.py").is_file():
            return (root / "do-work").resolve()
    for root in candidates:
        if (root / "do-work" / "capture_the_screen" / "types.py").is_file():
            return (root / "do-work").resolve()
    return bundled / "do-work"


_CAPTURE_TOOL = str(_capture_do_work())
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


__all__ = ["DisplayGeometry", "Frame", "Message", "ToolSpec"]
