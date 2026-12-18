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
import re
import sys
import time

import httpx

from .stt import LocalURLError, loopback_url

# A line's words stay recognisable this long after it ends: the transcript of an utterance that ended on its tail
# arrives a moment later.
ECHO_TAIL_S = 5.0
# An utterance is this Mac's own voice when at least this share of its words are words of a line being said.
OWN_WORDS_SHARE = 0.7


def words(text: str) -> list[str]:
    return re.findall(r"\w+", text.lower())


class Speaker:
    """The open microphone is never closed while a line is said (making the sound can take seconds, and a line can
    wait behind others or for the server): every utterance is transcribed, and one made of the words being said is
    this Mac's own voice (own_voice), never the person's. The person talking over a line keeps their own words."""

    def __init__(self, base_url: str, voice: str = ""):
        self.base_url = base_url
        self.voice = voice
        self._lock = asyncio.Lock()  # FIFO: lines are sent in the order they were said
        self._tasks: set[asyncio.Task] = set()
        self._warned = False
        self._lines: list[dict] = []  # {"words": set, "ended": monotonic time or None while waiting or playing}
        self._queue: list[dict] = []  # {"text", "voice", "task"} of each line not yet finished, in the order said
        self.held = False  # paused (hold): lines said now are kept, not spoken
        self._kept: list[tuple[str, str]] = []  # (text, voice) kept while held, said again on release()

    def own_voice(self, text: str) -> bool:
        """True when `text`, heard by the microphone, is mostly the words of a line this Mac is saying or ended
        under ECHO_TAIL_S ago."""
        now = time.monotonic()
        self._lines = [line for line in self._lines if line["ended"] is None or now - line["ended"] < ECHO_TAIL_S]
        heard = words(text)
        if not heard or not self._lines:
            return False
        said = set().union(*(line["words"] for line in self._lines))
        return sum(w in said for w in heard) >= OWN_WORDS_SHARE * len(heard)

    @property
    def busy(self) -> bool:
        """True while a line is being made, waits its turn or plays."""
        return bool(self._tasks)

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
        """Speak `text` after every line said before it; returns at once. Held: the line is kept for release()."""
        if self.held:
            self._kept.append((text, voice or self.voice))
            return
        line = {"words": set(words(text)), "ended": None}
        self._lines.append(line)
        task = asyncio.get_running_loop().create_task(self._say(text, voice or self.voice))
        self._tasks.add(task)
        self._queue.append({"text": text, "voice": voice or self.voice, "task": task})

        def done(task: asyncio.Task) -> None:
            self._tasks.discard(task)
            self._queue = [entry for entry in self._queue if entry["task"] is not task]
            line["ended"] = time.monotonic()

        task.add_done_callback(done)

    async def hold(self) -> None:
        """Pause: silence the line playing now and keep every line not yet finished, in order, for release().
        Nothing is cancelled for good: the kept lines are said again (lead decision D6)."""
        self.held = True
        unfinished, self._queue = self._queue, []
        self._kept = [(entry["text"], entry["voice"]) for entry in unfinished] + self._kept
        for entry in unfinished:
            entry["task"].cancel()
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                await client.post(f"{self.base_url}/audio/stop")
        except httpx.TransportError:
            pass

    def release(self) -> None:
        """Resume: the lines kept during the pause are said, in the order they were said."""
        self.held = False
        kept, self._kept = self._kept, []
        for text, voice in kept:
            self.say(text, voice)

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
        """Silence the line playing and drop every line waiting, kept ones included."""
        self._kept = []
        self._queue = []
        for task in list(self._tasks):
            task.cancel()
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                await client.post(f"{self.base_url}/audio/stop")
        except httpx.TransportError:
            pass
