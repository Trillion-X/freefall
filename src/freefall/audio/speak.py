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
import functools
import json
import os
import shutil
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import httpx

from .. import tools_root
from ..clock import ClockOffset, LineClock, keep_row
from .reply_playback import ReplyPlayback
from .stt import LocalURLError, loopback_url

# A line's words stay recognisable this long after it ends: the transcript of an utterance that ended on its tail
# arrives a moment later.
ECHO_TAIL_S = 5.0
# The own-voice check is the Workshop tool tell-our-own-voice-from-what-was-heard, run with node from its registry copy.
# Its echo settings and notification rows are data (own_voice.json), not code.


@functools.cache
def _own_voice_rows() -> dict:
    """The echo tool's input rows (audio/own_voice.json), read when first used, never at import: a brain without the
    file still starts, and the check is off with one log line."""
    return json.loads(Path(__file__).with_name("own_voice.json").read_text(encoding="utf-8"))


# Where the copied tool is: the repo's tools/ in a checkout, the app's Resources/brain/tools in the packaged app
# (src/freefall/brain_tools.json lists the files the build copies). The location is read when first used.
OWN_VOICE_TOOL = "tell-our-own-voice-from-what-was-heard"
# Runs the tool's do-work check: the JSON input comes on stdin, its answer goes to stdout as JSON.
_OWN_VOICE_RUNNER = (
    "const [file] = process.argv.slice(1);"
    "let raw = '';"
    "process.stdin.on('data', (chunk) => { raw += chunk; });"
    "process.stdin.on('end', async () => {"
    "const { checkHeardEcho } = await import(file);"
    "process.stdout.write(JSON.stringify(await checkHeardEcho(JSON.parse(raw))));"
    "});"
)


def _iso(epoch: float) -> str:
    return datetime.fromtimestamp(epoch, timezone.utc).isoformat()


class Speaker:
    """The open microphone is never closed while a line is said (making the sound can take seconds, and a line can
    wait behind others or for the server): every utterance is transcribed, and one made of the words being said is
    this Mac's own voice (own_voice), never the person's. The person talking over a line keeps their own words."""

    def __init__(
        self,
        base_url: str,
        voice: str = "",
        timing_dir: str | None = None,
        offset: ClockOffset | None = None,
        playback: ReplyPlayback | None = None,
    ):
        self.base_url = base_url
        self.voice = voice
        self.timing_dir = timing_dir  # data_dir: each spoken reply's clock row is kept under data_dir/timing (V11.1)
        self.offset = offset
        self.playback = playback  # keyed parts and attention rows (V22): a keyed part plays here only while this Mac holds attention
        self._replies: set[str] = set()  # replies with keyed parts this Mac has been given
        self._chains: set[str] = set()  # replies whose keyed parts are playing here now
        self._chain_tasks: set[asyncio.Task] = set()
        self._lock = asyncio.Lock()  # FIFO: lines are sent in the order they were said
        self._tasks: set[asyncio.Task] = set()
        self._warned = False
        self._own_voice_warned = False
        self._lines: list[dict] = []  # {"text": str, "ended": monotonic time or None while waiting or playing}
        self._queue: list[dict] = []  # {"text", "voice", "task"} of each line not yet finished, in the order said
        self.held = False  # paused (hold): lines said now are kept, not spoken
        self._kept: list[tuple[str, str, LineClock | None]] = []  # (text, voice, clock) kept while held, said again on release()

    async def own_voice(self, text: str) -> bool:
        """True when the tool says `text`, heard by the microphone, echoes a line this Mac is saying or ended under
        ECHO_TAIL_S ago. A check that cannot run answers False and is logged, so the words stay the person's."""
        now = time.monotonic()
        self._lines = [line for line in self._lines if line["ended"] is None or now - line["ended"] < ECHO_TAIL_S]
        if not text.strip() or not self._lines:
            return False
        wall = time.time()
        notices = [
            {
                "kind": "update",
                "seq": seq,
                "at": _iso(wall - (now - (line["ended"] if line["ended"] is not None else now))),
                "title": "",
                "body": line["text"],
                "results": {"voice": {"sent": True}},
            }
            for seq, line in enumerate(self._lines, start=1)
        ]
        payload = {**_own_voice_rows()["input"], "notices": notices, "text": text, "at": _iso(wall)}
        node = shutil.which("node")
        tool = tools_root.root() / OWN_VOICE_TOOL / "do-work" / "check-heard-echo.mjs"
        if node is None or not tool.is_file():
            # Said once: without node or the copied tool the person's words are kept, and every line still plays.
            if not self._own_voice_warned:
                self._own_voice_warned = True
                print(f"[freefall] own voice not checked: {_own_voice_rows()['owner']} or node is missing", file=sys.stderr, flush=True)
            return False
        proc = await asyncio.create_subprocess_exec(
            node,
            "-e",
            _OWN_VOICE_RUNNER,
            tool.as_uri(),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            out, err = await asyncio.wait_for(proc.communicate(json.dumps(payload).encode()), _own_voice_rows()["timeout_s"])
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()
            print(f"[freefall] own voice not checked: {_own_voice_rows()['owner']} took over {_own_voice_rows()['timeout_s']} s", file=sys.stderr, flush=True)
            return False
        if proc.returncode != 0:
            print(f"[freefall] own voice not checked: {err.decode(errors='replace')[:200]}", file=sys.stderr, flush=True)
            return False
        return json.loads(out).get("echo") is not None

    @property
    def busy(self) -> bool:
        """True while a line is being made, waits its turn or plays."""
        return bool(self._tasks)

    @classmethod
    def from_config(cls, cfg, offset: ClockOffset | None = None) -> Speaker | None:
        """The speaker `cfg.speak` names, or None when spoken replies are off."""
        spec = (getattr(cfg, "speak", "") or "").strip()
        if not spec:
            return None
        try:
            url = loopback_url(cfg.base_url_unchecked(spec))
        except LocalURLError as exc:
            print(f"[freefall] say lines stay unspoken: {exc}", file=sys.stderr, flush=True)
            return None
        data_dir = getattr(cfg, "data_dir", None)
        return cls(
            url,
            getattr(cfg, "voice", "") or "",
            timing_dir=data_dir,
            offset=offset,
            playback=ReplyPlayback.in_data_dir(data_dir),
        )

    def touch(self, device: str) -> None:
        """A device was touched, so it holds attention (V22). Replies waiting on this Mac start where they stopped."""
        if self.playback is None:
            return
        self.playback.touch(device)
        if device == "mac":
            for reply in self._replies:
                self._start_chain(reply)

    def say(
        self, text: str, voice: str | None = None, clock: LineClock | None = None, reply: str | None = None
    ) -> None:
        """Speak `text` after every line said before it; returns at once. Held: the line is kept for release().
        `clock` is the spoken line's LineClock (V11.1). `reply` keys the line as the next part of that reply (V22): the
        part is kept in the playback row and plays on whichever device holds attention, from the next unplayed key."""
        if reply is not None and self.playback is not None:
            self.playback.add_part(reply, text, voice or self.voice)
            self._replies.add(reply)
            self._start_chain(reply)
            return
        if self.held:
            self._kept.append((text, voice or self.voice, clock))
            return
        line = {"text": text, "ended": None}
        self._lines.append(line)
        task = asyncio.get_running_loop().create_task(self._say(text, voice or self.voice, clock))
        self._tasks.add(task)
        self._queue.append({"text": text, "voice": voice or self.voice, "task": task, "clock": clock})

        def done(task: asyncio.Task) -> None:
            self._tasks.discard(task)
            self._queue = [entry for entry in self._queue if entry["task"] is not task]
            line["ended"] = time.monotonic()

        task.add_done_callback(done)

    async def hold(self) -> None:
        """Pause: silence the line playing now and keep every line not yet finished, in order, for release().
        Nothing is cancelled for good: the kept lines are said again (lead decision D6)."""
        self.held = True
        for task in list(self._chain_tasks):
            task.cancel()  # a keyed part not acknowledged is said again on release()
        unfinished, self._queue = self._queue, []
        self._kept = [(entry["text"], entry["voice"], entry["clock"]) for entry in unfinished] + self._kept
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
        for text, voice, clock in kept:
            self.say(text, voice, clock)
        for reply in self._replies:
            self._start_chain(reply)

    def _start_chain(self, reply: str) -> None:
        """Plays the keyed parts of `reply` in order, from the next unplayed key, while this Mac holds attention."""
        if reply in self._chains or self.held or self.playback is None or self.playback.holder() != "mac":
            return
        self._chains.add(reply)
        task = asyncio.get_running_loop().create_task(self._chain(reply))
        self._tasks.add(task)
        self._chain_tasks.add(task)

        def done(task: asyncio.Task) -> None:
            self._tasks.discard(task)
            self._chain_tasks.discard(task)
            self._chains.discard(reply)

        task.add_done_callback(done)

    async def _chain(self, reply: str) -> None:
        while not self.held and self.playback.holder() == "mac":
            part = self.playback.next_part(reply)
            if part is None or not await self._say_keyed(reply, part):
                return

    async def _say_keyed(self, reply: str, part: dict) -> bool:
        line = {"text": part["text"], "ended": None}
        self._lines.append(line)
        try:
            return bool(await self._say(part["text"], part["voice"] or self.voice, None, keyed=(reply, part["key"])))
        finally:
            line["ended"] = time.monotonic()

    def _my_turn(self, reply: str, key: int) -> bool:
        """True only while this Mac holds attention and `key` is the next part the reply has to play."""
        part = self.playback.next_part(reply)
        return not self.held and self.playback.holder() == "mac" and part is not None and part["key"] == key

    async def _say(self, text: str, voice: str, clock: LineClock | None = None, keyed: tuple[str, int] | None = None) -> bool:
        body = {"input": text, **({"voice": voice} if voice else {})}
        async with self._lock:
            if keyed is not None and not self._my_turn(*keyed):
                return False
            try:
                async with httpx.AsyncClient(timeout=300) as client:
                    if clock is not None:
                        clock.mark("say_sent")
                    async with client.stream("POST", f"{self.base_url}/audio/say", json=body) as r:
                        status = r.status_code
                        detail = None if status == 200 else (await r.aread()).decode(errors="replace")[:200]
                        if clock is not None and "say_headers" not in clock.marks:
                            # The voice server has the sound; its device time is not seen here (G-V11-1). One row per
                            # spoken reply: the reply's later sentences share this clock and do not write again.
                            clock.mark("say_headers")
                            if self.timing_dir is not None:
                                keep_row(self.timing_dir, clock, self.offset)
                if status != 200:
                    print(f"[freefall] say not spoken: {detail or status}", file=sys.stderr, flush=True)
                    return False
                if keyed is not None:
                    self.playback.ack(keyed[0], keyed[1], "mac")
                return True
            except httpx.TransportError:
                if not self._warned:
                    self._warned = True
                    print(f"[freefall] say not spoken: no voice server at {self.base_url}", file=sys.stderr, flush=True)
                return False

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
