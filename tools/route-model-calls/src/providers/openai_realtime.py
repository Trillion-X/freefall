"""One explicit turn per WebSocket. Audio chunks are raw mono PCM16LE at 24 kHz.

Supports Instant Connect standby socket pre-warming (`prewarm()` / `close_standby()`):
the TCP+TLS+WebSocket handshake can be completed before push-to-talk is pressed so
`stream()` starts sending audio immediately with zero connection wait, falling back
cleanly to a cold connection if the standby socket expired or closed.
"""

from __future__ import annotations

import asyncio
import base64
import json
import os
import ssl
import time
from dataclasses import asdict
from typing import Callable
from urllib.parse import urlencode

import certifi
from websockets.asyncio.client import connect

from . import _runtime
from .base import ProviderError, StreamTiming, canonical_tools
from .openai_responses import image_part


def _ws_alive(ws) -> bool:
    """Best-effort liveness check across websockets versions and test doubles."""
    if ws is None:
        return False
    if getattr(ws, "close_code", None) is not None:
        return False
    if getattr(ws, "closed", False) is True:
        return False
    state = getattr(ws, "state", None)
    if getattr(state, "name", None) in ("CLOSING", "CLOSED"):
        return False
    return True


class OpenAIRealtime:
    supports_images = True
    supports_audio_in = True

    def __init__(
        self,
        model="gpt-realtime-2.1",
        *,
        api_key=None,
        base_url="https://api.openai.com/v1",
        standby_ttl_s: float = 45.0,
        clock: Callable[[], float] = time.monotonic,
    ):
        self.model = model
        self.name = f"openai-realtime:{model}"
        self.api_key = api_key
        self.base_url = base_url.rstrip("/")
        self.standby_ttl_s = max(0.0, float(standby_ttl_s))
        self._clock = clock
        self._standby_lock = asyncio.Lock()
        self._standby_cm = None
        self._standby_ws = None
        self._standby_at: float | None = None

    def _connect_cm(self):
        key = self.api_key or os.environ.get("OPENAI_API_KEY")
        if not key:
            raise ProviderError("OPENAI_API_KEY is not set")
        url = self.base_url.replace("https://", "wss://", 1) + "/realtime?" + urlencode({"model": self.model})
        return connect(
            url,
            ssl=ssl.create_default_context(cafile=certifi.where()),
            additional_headers={"Authorization": f"Bearer {key}"},
            proxy=_runtime.ws_proxy(url),
        )

    def _standby_is_fresh(self) -> bool:
        if self._standby_ws is None or self._standby_at is None:
            return False
        if (self._clock() - self._standby_at) > self.standby_ttl_s:
            return False
        return _ws_alive(self._standby_ws)

    async def _close_cm(self, cm) -> None:
        if cm is None:
            return
        try:
            await cm.__aexit__(None, None, None)
        except Exception:
            pass

    async def prewarm(self, *, best_effort: bool = False) -> bool:
        """Open a standby WebSocket ahead of push-to-talk (Instant Connect).

        Idempotent: returns True immediately if a fresh standby socket is already
        ready. When `best_effort=True`, swallows handshake errors and returns False.
        """
        async with self._standby_lock:
            if self._standby_is_fresh():
                return True
            old_cm = self._standby_cm
            self._standby_cm = None
            self._standby_ws = None
            self._standby_at = None
            await self._close_cm(old_cm)
            try:
                cm = self._connect_cm()
                ws = await cm.__aenter__()
            except Exception as exc:
                if best_effort:
                    return False
                if isinstance(exc, ProviderError):
                    raise
                raise ProviderError(f"Realtime prewarm failed: {exc}") from exc
            self._standby_cm = cm
            self._standby_ws = ws
            self._standby_at = self._clock()
            return True

    async def close_standby(self) -> None:
        """Close any idle standby socket held by `prewarm()`."""
        async with self._standby_lock:
            cm = self._standby_cm
            self._standby_cm = None
            self._standby_ws = None
            self._standby_at = None
        await self._close_cm(cm)

    async def _take_standby(self):
        async with self._standby_lock:
            cm, ws = self._standby_cm, self._standby_ws
            fresh = self._standby_is_fresh()
            self._standby_cm = None
            self._standby_ws = None
            self._standby_at = None
        if fresh and cm is not None and ws is not None:
            return cm, ws
        await self._close_cm(cm)
        return None, None

    async def _run_turn(self, ws, messages, *, images, tools, max_tokens, audio):
        async def send(kind, **fields):
            await ws.send(json.dumps({"type": kind, **fields}))

        session = {
            "type": "realtime",
            "output_modalities": ["text"],
            "max_output_tokens": max_tokens,
            "audio": {
                "input": {
                    "turn_detection": None,
                    "format": {"type": "audio/pcm", "rate": 24000},
                }
            },
        }
        if tools:
            session["tools"] = [{"type": "function", **asdict(t)} for t in canonical_tools(tools)]
        instructions = [m.content for m in messages if m.role in ("system", "developer")]
        if instructions:
            session["instructions"] = "\n".join(instructions)
        await send("session.update", session=session)
        for message in messages:
            if message.role in ("system", "developer"):
                continue
            kind = "output_text" if message.role == "assistant" else "input_text"
            await send(
                "conversation.item.create",
                item={
                    "type": "message",
                    "role": message.role,
                    "content": [{"type": kind, "text": message.content}],
                },
            )
        for frame in images:
            await send(
                "conversation.item.create",
                item={
                    "type": "message",
                    "role": "user",
                    "content": [image_part(frame)],
                },
            )
        size = 0
        if audio is not None:
            async for chunk in audio:
                if chunk:
                    size += len(chunk)
                    await send(
                        "input_audio_buffer.append",
                        audio=base64.b64encode(chunk).decode("ascii"),
                    )
        if size:
            await send("input_audio_buffer.commit")
        await send("response.create")
        while True:
            # asyncio.timeout around the read only (never the yield), not
            # wait_for: on Python 3.11 wait_for drops a cancel that lands
            # as a message arrives.
            async with asyncio.timeout(60):
                raw = await ws.recv()
            event = json.loads(raw)
            if event["type"] == "response.output_text.delta":
                self.timing.mark_token()
                yield event["delta"]
            elif event["type"] == "error":
                raise ProviderError(f"Realtime error: {event['error'].get('code')}")
            elif event["type"] == "response.done":
                self.timing.mark_done()
                status = event["response"]["status"]
                if status != "completed":
                    raise ProviderError(f"Realtime response: {status}")
                return

    async def stream(self, messages, *, images=(), tools=(), max_tokens=800, audio=None):
        """Supply a finite async iterable of PCM chunks via audio to stream an utterance."""
        self.timing = StreamTiming()
        standby_cm, standby_ws = await self._take_standby()
        if standby_ws is not None:
            self.timing.prewarmed = True
            self.timing.mark_headers()
            try:
                async for delta in self._run_turn(
                    standby_ws, messages, images=images, tools=tools, max_tokens=max_tokens, audio=audio
                ):
                    yield delta
            finally:
                await self._close_cm(standby_cm)
            return

        async with self._connect_cm() as ws:
            self.timing.prewarmed = False
            self.timing.mark_headers()
            async for delta in self._run_turn(
                ws, messages, images=images, tools=tools, max_tokens=max_tokens, audio=audio
            ):
                yield delta


def create(model, config):
    return OpenAIRealtime(
        model,
        api_key=config.api_key("openai"),
        base_url=config.base_url("openai") or "https://api.openai.com/v1",
    )
