"""The shapes a model call takes: a chat message, a screen frame and a tool description.

Owned by this tool. A caller passes objects with these attributes (a dataclass of its own with the same fields works).
"""

from __future__ import annotations

import base64
from dataclasses import dataclass, field
from typing import Any, Literal


@dataclass
class Message:
    """One chat message. `content` is plain text; images travel separately."""

    role: Literal["system", "user", "assistant"]
    content: str


@dataclass
class Frame:
    """One captured screen frame, same fields and order as the capture tool's Frame (tools/capture-the-screen).
    Providers read only jpeg, width, height, mime and b64(); `display` is the caller's geometry, typed loosely here
    so this tool never imports the capture tool."""

    jpeg: bytes
    width: int  # pixels
    height: int  # pixels
    t: float = 0.0  # clock seconds at capture
    seq: int = 0
    display: Any = None
    changed: bool = True
    diff: float = 0.0  # 0..255
    label: str = ""
    meta: dict[str, Any] = field(default_factory=dict)

    @property
    def mime(self) -> str:
        return "image/jpeg"

    def b64(self) -> str:
        return base64.b64encode(self.jpeg).decode("ascii")

    def data_url(self) -> str:
        return f"data:image/jpeg;base64,{self.b64()}"


@dataclass
class ToolSpec:
    """Optional function/tool description. Most adapters ignore tools."""

    name: str
    description: str
    parameters: dict[str, Any] = field(default_factory=dict)
