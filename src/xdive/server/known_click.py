"""Thin glue loading canonical known-element click resolver from tools/talk-to-my-ais-by-voice."""

from __future__ import annotations

import importlib
import sys

from .._budag import ensure_voice_turn

ensure_voice_turn()
_mod = importlib.import_module("voice_turn.server.known_click")
sys.modules[__name__] = _mod
