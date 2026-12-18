"""The live-watch event log: one JSON line per real event, kept in the data folder.

An event is a fact that happened: a job started, a step or check was written by the
task store, a job finished, or the person's words were heard. Nothing here invents a
status line. Each event has a sequence number (never a wall clock) so a page reads
"everything after seq N" in order.
"""

from __future__ import annotations

import json
import threading
import time
from pathlib import Path

FILE_NAME = "events.jsonl"
KEEP_IN_MEMORY = 5000  # the newest events a page can read back; the file keeps them all


class Store:
    def __init__(self, data_dir: str | Path):
        folder = Path(data_dir).expanduser() / "watch"
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.path = folder / FILE_NAME
        self._lock = threading.Lock()
        self._events: list[dict] = []
        self._seq = 0
        if self.path.exists():
            for line in self.path.read_text(encoding="utf-8").splitlines():
                if not line.strip():
                    continue
                event = json.loads(line)
                self._seq = max(self._seq, event["seq"])
                self._events.append(event)
            del self._events[:-KEEP_IN_MEMORY]

    def add(self, job: str, kind: str, text: str, *, ok: bool | None = None) -> dict:
        """Keep one real event. `job` is the task id ("" for words heard on the line)."""
        with self._lock:
            self._seq += 1
            event = {
                "seq": self._seq,
                "ts": time.time(),
                "job": job,
                "kind": kind,
                "text": text[:400],
            }
            if ok is not None:
                event["ok"] = ok
            with self.path.open("a", encoding="utf-8") as f:
                f.write(json.dumps(event, ensure_ascii=False) + "\n")
            self._events.append(event)
            del self._events[:-KEEP_IN_MEMORY]
            return event

    def read(self, job: str | None = None, after: int = 0) -> list[dict]:
        """Events after sequence `after`, for one job (its own events) or every job when None."""
        with self._lock:
            return [e for e in self._events if e["seq"] > after and (job is None or e["job"] == job)]

    def words_since(self, seq: int) -> list[dict]:
        """The words heard (job "") after sequence `seq`, in order."""
        return self.read(job="", after=seq)

    def last_seq(self) -> int:
        with self._lock:
            return self._seq
