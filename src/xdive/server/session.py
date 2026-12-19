"""Thin glue binding canonical `voice_turn.server.session` with xdive's VoiceGate event & Screen-Layer bridge."""

from __future__ import annotations

import asyncio
import importlib
import sys
from typing import Any

from .._budag import ensure_voice_turn
from .. import marks_adapter

ensure_voice_turn()
_base = importlib.import_module("voice_turn.server.session")

if not getattr(_base.Session, "_xdive_wired", False):
    _orig_init = _base.Session.__init__

    def _xdive_init(self, *args: Any, screen_layer_bridge: Any | None = None, **kwargs: Any) -> None:
        _orig_init(self, *args, **kwargs)
        self.screen_layer_bridge = screen_layer_bridge
        if getattr(self, "voice_gate", None) is not None:
            self.voice_gate.on_reject = self._handle_voice_gate_reject

    def _handle_voice_gate_reject(self, rejection: dict[str, Any]) -> None:
        payload = dict(rejection)
        try:
            loop = asyncio.get_running_loop()
            loop.create_task(self.emit("voice_gate_rejected", **payload))
        except RuntimeError:
            pass

    async def _handle_act_draw_lines(
        self,
        lines: list[str],
        *,
        made_by: str = "actor:xdive",
        layer_path: str | None = None,
    ) -> list[dict[str, Any]]:
        bridge = getattr(self, "screen_layer_bridge", None)
        if bridge is not None:
            return await bridge.apply_act_draw_lines_and_broadcast(
                lines, made_by=made_by, layer_path=layer_path
            )
        return [
            marks_adapter.command_to_operation(line, made_by=made_by, layer_path=layer_path or "/workspace/default")
            for line in lines
            if str(line).strip()
        ]

    _base.Session.__init__ = _xdive_init  # type: ignore[method-assign]
    _base.Session._handle_voice_gate_reject = _handle_voice_gate_reject  # type: ignore[attr-defined]
    _base.Session.handle_act_draw_lines = _handle_act_draw_lines  # type: ignore[attr-defined]
    _base.Session._xdive_wired = True  # type: ignore[attr-defined]

sys.modules[__name__] = _base
