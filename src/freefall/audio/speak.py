"""Spoken `say` lines: every line any client's `say` sends is spoken on this Mac.

The words go to a local voice server (tools/voice-local-server) on loopback,
which makes the sound with a speech model on this computer and plays it on
this Mac's speakers, in order. The voice is a row the server reads: a client
names a voice id (MCP: FREEFALL_VOICE), else `voice` in config, else the
server's default row. Speaking never changes what a line does, and it runs in
every mode: dry-run, Background, Drive and Guide. A server that is not running
is said once in the log and the lines go on unspoken.
"""

from __future__ import annotations

import asyncio
import sys
import time

import httpx

from .stt import LocalURLError, loopback_url

# After a line ends, the room still carries it for a moment: an open microphone ignores this much more.
ECHO_TAIL_S = 0.4


class Speaker:
    def __init__(self, base_url: str, voice: str = ""):
        self.base_url = base_url
        self.voice = voice
        self._lock = asyncio.Lock()  # FIFO: lines are sent in the order they were said
        self._tasks: set[asyncio.Task] = set()
        self._warned = False
        self._ended = float("-inf")  # monotonic time the last line ended

    @property
    def speaking(self) -> bool:
        """A line is playing or waiting, or ended under ECHO_TAIL_S ago: an open microphone would hear this Mac's
        own voice, so what it picks up now is not the person."""
        return bool(self._tasks) or time.monotonic() - self._ended < ECHO_TAIL_S

    def _done(self, task: asyncio.Task) -> None:
        self._tasks.discard(task)
        self._ended = time.monotonic()

    @classmethod
    def from_config(cls, cfg) -> Speaker | None:
        """The speaker `cfg.speak` names, or None when spoken replies are off."""
        spec = (getattr(cfg, "speak", "") or "").strip()
        if not spec:
            return None
        try:
            url = loopback_url(cfg.base_url_unchecked(spec))
        except LocalURLError as exc:
            print(f"[freefall] say lines stay unspoken: {exc}", file=sys.stderr, flush=True)
            return None
        return cls(url, getattr(cfg, "voice", "") or "")

    def say(self, text: str, voice: str | None = None) -> None:
        """Speak `text` after every line said before it; returns at once."""
        task = asyncio.get_running_loop().create_task(self._say(text, voice or self.voice))
        self._tasks.add(task)
        task.add_done_callback(self._done)

    async def _say(self, text: str, voice: str) -> None:
        body = {"input": text, **({"voice": voice} if voice else {})}
        async with self._lock:
            try:
                async with httpx.AsyncClient(timeout=300) as client:
                    r = await client.post(f"{self.base_url}/audio/say", json=body)
                if r.status_code != 200:
                    print(
                        f"[freefall] say not spoken: {r.json().get('error', r.status_code)}",
                        file=sys.stderr,
                        flush=True,
                    )
            except httpx.TransportError:
                if not self._warned:
                    self._warned = True
                    print(f"[freefall] say not spoken: no voice server at {self.base_url}", file=sys.stderr, flush=True)

    async def voices(self, timeout_s: float = 1.0) -> list[dict] | None:
        """The voice server's voices now ([{id, label, default}], label from its `name`), or None when it does not answer: a client that
        speaks lines itself stays silent only when this Mac really speaks them, and picks each agent's voice from these."""
        try:
            async with httpx.AsyncClient(timeout=timeout_s) as client:
                r = await client.get(f"{self.base_url}/audio/voices")
            rows = r.json().get("voices") if r.status_code == 200 else None
        except (httpx.HTTPError, ValueError, AttributeError):
            return None
        if not isinstance(rows, list):
            return None
        return [
            {"id": v["id"], "label": str(v.get("name") or v["id"]), "default": v.get("default") is True}
            for v in rows
            if isinstance(v, dict) and isinstance(v.get("id"), str)
        ]

    async def stop(self) -> None:
        """Silence the line playing and drop every line waiting."""
        for task in list(self._tasks):
            task.cancel()
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                await client.post(f"{self.base_url}/audio/stop")
        except httpx.TransportError:
            pass
