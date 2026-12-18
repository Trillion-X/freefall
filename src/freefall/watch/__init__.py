"""Live watch: the words heard on screen, progress speech for each job, and a link to each job's live step.

Every event is a real one. The sources are the three that already exist in the session:

- a job (a task) starts, writes a step or check (its notes) or finishes: the `task.updated` event
  the session publishes, so the link and each step come from the task store, not from a guess;
- the person's words: each line the session hears (`Watch.heard`), kept as it is heard;
- silence: a job with no new real event for 60 s says its last real event once.

Progress speech is on or off by the row in watch/progress.json (progress.py). A job's link is
its page on this Mac (server.py). Nothing here starts, stops or changes a job.
"""

from __future__ import annotations

import asyncio
import time
from collections.abc import Awaitable, Callable
from pathlib import Path

from . import progress
from .server import start as start_server
from .store import Store

SILENT_AFTER_S = 60.0  # a job with no new real event this long says its last one, once
TICK_S = 5.0  # how often the silence clock is read
FAILED_WORDS = ("failed", "refused", "did not", "could not", "error", "timed out", "not run")

Emit = Callable[..., Awaitable[None]]


class Watch:
    def __init__(self, data_dir: str | Path, say: Callable[[str], object] | None = None):
        self.data_dir = Path(data_dir).expanduser()
        self.store = Store(self.data_dir)
        self.say = say  # speaks one progress line on this Mac; None when nothing speaks
        self._jobs: dict[str, dict] = {}
        self._ticker: asyncio.Task | None = None

    def _speak(self, line: str) -> None:
        if self.say is not None and progress.is_on(self.data_dir):
            self.say(line[:200])

    def link(self, job: str) -> str:
        return f"http://127.0.0.1:{start_server(self.store, self.data_dir)}/watch/{job}"

    async def task(self, data: dict, emit: Emit) -> None:
        """Record what a `task.updated` event says has really happened for that job."""
        job = str(data["task_id"])
        title = data.get("title", "")
        state = data.get("state", "")
        notes = [str(n) for n in (data.get("notes") or [])]
        st = self._jobs.get(job)
        if st is None:
            # First sight in this session (a reconnect re-sends every task): what the store already kept is
            # not new, so it is neither kept again nor spoken again.
            past = self.store.read(job=job)
            st = self._jobs[job] = {
                "notes": [e["text"] for e in past if e["kind"] in ("check", "failed")],
                "started": any(e["kind"] == "started" for e in past),
                "finished": any(e["kind"] == "finished" for e in past),
                "said_for": None,
            }
            await emit("watch.link", task_id=data["task_id"], url=self.link(job))
        if state == "active" and not st["started"]:
            st["started"] = True
            self.store.add(job, "started", title)
            self._speak(f"Started: {title}.")
        prev = st["notes"]
        new = notes[len(prev):] if notes[: len(prev)] == prev else [n for n in notes if n not in prev]
        for note in new:
            failed = any(w in note.lower() for w in FAILED_WORDS)
            self.store.add(job, "failed" if failed else "check", note, ok=not failed)
            if failed:
                self._speak(note)  # the task's own words for the failed check, never a rewording
        st["notes"] = prev + new
        if state in ("done", "stopped") and not st["finished"]:
            st["finished"] = True
            outcome = "stopped" if state == "stopped" else "finished"
            self.store.add(job, "finished", f"{outcome}: {title}")
            self._speak(f"{outcome.capitalize()}: {title}.")
        if self._ticker is None:
            self._ticker = asyncio.get_running_loop().create_task(self._sweep())

    def heard(self, text: str) -> bool:
        """Keep the words heard. True when the whole line was the progress switch, so it is not planned."""
        line = text.strip()
        if not line:
            return False
        self.store.add("", "words", line)
        on = progress.switch_in(line)
        if on is None:
            return False
        progress.set_on(self.data_dir, on, line)
        if on:
            self._speak("Progress on.")
        return True

    async def _sweep(self) -> None:
        while True:
            await asyncio.sleep(TICK_S)
            self.silent_check(time.time())

    def silent_check(self, now: float) -> None:
        for job, st in self._jobs.items():
            if not st["started"] or st["finished"]:
                continue
            real = [e for e in self.store.read(job=job) if e["kind"] != "silence"]
            if not real:
                continue
            last = real[-1]
            if now - last["ts"] < SILENT_AFTER_S or st["said_for"] == last["seq"]:
                continue
            st["said_for"] = last["seq"]
            self.store.add(job, "silence", f"No new event for {int(SILENT_AFTER_S)} s. Last real event: {last['text']}")
            self._speak(f"No new event for a minute. Last event: {last['text']}")
