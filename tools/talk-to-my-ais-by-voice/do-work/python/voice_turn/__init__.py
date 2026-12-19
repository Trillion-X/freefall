"""Canonical voice-turn orchestration & spoken conversation runtime (`talk-to-my-ais-by-voice`).

Owns ONLY voice-turn orchestration: command grammar (`commands`), streaming brain loop
(`brain`), spoken session/dispatch/hearing/mic/conversation/fan-out (`server`), and turn
timing (`clock`). All orthogonal capabilities (screen capture, OS input, live audio,
model routing, secret redaction, privacy/telemetry, element tables, routines, settings,
step logs, marks) come from their own canonical sibling tools or host hooks via `configure(...)`.
"""

from . import _runtime, brain, clock, commands, console, server, types, what_was_said
from ._runtime import configure

__all__ = [
    "brain",
    "clock",
    "commands",
    "configure",
    "console",
    "server",
    "types",
    "what_was_said",
    "_runtime",
]
