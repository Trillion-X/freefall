"""Thin glue loading canonical first-response timing from tools/talk-to-my-ais-by-voice."""

from __future__ import annotations

import importlib
import sys

from .._budag import ensure_voice_turn

ensure_voice_turn()
_mod = importlib.import_module("voice_turn.server.first_response")
sys.modules[__name__] = _mod
