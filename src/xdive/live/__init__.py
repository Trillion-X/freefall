"""Thin glue loading canonical realtime live streaming from tools/route-model-calls/src/live."""

from __future__ import annotations

import importlib
import sys

from .._budag import ensure_live_configured

_live = ensure_live_configured()
for _name in ("agent", "base", "fake", "gemini", "interactions", "openai", "qwen", "resolve", "_runtime"):
    _sub = importlib.import_module(f"live.{_name}")
    globals()[_name] = _sub
    sys.modules[f"{__name__}.{_name}"] = _sub

for _sym in getattr(_live, "__all__", ()):
    globals()[_sym] = getattr(_live, _sym)

DEFAULT_LIVE = _live.DEFAULT_LIVE
LIVE_VENDORS = _live.LIVE_VENDORS
FALLBACKS = _live.FALLBACKS
make_backend = _live.make_backend
fallbacks = _live.fallbacks
__all__ = list(getattr(_live, "__all__", ()))
