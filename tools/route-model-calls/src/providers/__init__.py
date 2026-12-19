"""Canonical model provider adapters (httpx + websockets only, zero vendor SDKs).

Each submodule exposes its Provider class and `create(model, config)` factory;
callers may invoke `configure(...)` once on startup to bind host-specific
redaction, key normalization, command quoting, or client metadata.
"""

from __future__ import annotations

import importlib
from types import ModuleType

from . import _http, _runtime, base
from ._runtime import configure
from .base import (
    Delta,
    Frame,
    Message,
    Provider,
    ProviderError,
    StreamTiming,
    ToolSpec,
    canonical_json_value,
    canonical_tools,
)

SUBMODULES: tuple[str, ...] = (
    "_runtime",
    "base",
    "_http",
    "anthropic",
    "chatgpt",
    "deepseek",
    "fake",
    "gemini",
    "gemini_computer_use",
    "gemini_live",
    "openai_compatible",
    "openai_realtime",
    "openai_responses",
    "openrouter",
    "vercel",
)


def load_submodule(name: str) -> ModuleType:
    """Import one provider submodule by name."""
    if name not in SUBMODULES:
        raise ImportError(f"unknown provider submodule: {name!r}")
    return importlib.import_module(f"{__name__}.{name}")


__all__ = [
    "SUBMODULES",
    "Delta",
    "Frame",
    "Message",
    "Provider",
    "ProviderError",
    "StreamTiming",
    "ToolSpec",
    "_http",
    "_runtime",
    "base",
    "canonical_json_value",
    "canonical_tools",
    "configure",
    "load_submodule",
]
