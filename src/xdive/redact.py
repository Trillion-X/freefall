"""Thin glue loading canonical secret redaction from tools/keep-secrets-out-of-answers."""

from __future__ import annotations

import sys

from ._budag import load_tool_file
from . import vendors as _vendors

_mod = load_tool_file(
    "keep-secrets-out-of-answers",
    "do-work/redact.py",
    alias=__name__,
    voice_turn_cache_key="redact",
)
_mod.set_key_envs(_vendors.key_env_table())
sys.modules[__name__] = _mod
