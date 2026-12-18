"""One clock per spoken line (V11.1): every mark is time.monotonic(), the same system clock in every process on this Mac.

The marks of one line, in the order they happen:
  last_voiced   the last voiced sample: the VAD's end minus its hangover (audio/vad.py EnergyVAD.hangover_ms)
  turn_done     the VAD (or the turn model, or the talk key) ended the line
  words_ready   the transcript of the line is known
  handoff_done  the words were given to the agent or to a fixed command (hearing.deliver)
  say_sent      the first sentence's request left this process (audio/speak.py)
  say_headers   the voice server answered that request: its sound is ready (its device time is NOT seen here; G-V11-1)

The answer path speaks before the handoff, so `say_request_ms` runs from words_ready to say_sent, never from handoff.

A row holds the marks and the derived ms, never the words: one JSON line per spoken reply in
data_dir/timing/<day>.jsonl (owner-only). A row carries the brain clock marks and the brain-minus-app clock offset
(D11) when the app has sent clock samples; `clock_offset_ms` is None until then.
"""

from __future__ import annotations

import json
import os
import statistics
import time
from collections import deque
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

OFFSET_SAMPLES = 32  # D11: the offset is the median of the last 32 samples


@dataclass
class LineClock:
    marks: dict[str, float] = field(default_factory=dict)

    def mark(self, name: str, at: float | None = None) -> None:
        """The first time a mark is set it stands; a second call with the same name is ignored."""
        self.marks.setdefault(name, time.monotonic() if at is None else at)

    def ms(self, a: str, b: str) -> float | None:
        if a in self.marks and b in self.marks:
            return round((self.marks[b] - self.marks[a]) * 1000, 1)
        return None

    def derived(self) -> dict[str, float | None]:
        return {
            "turn_ms": self.ms("last_voiced", "turn_done"),
            "words_ms": self.ms("turn_done", "words_ready"),
            "handoff_ms": self.ms("words_ready", "handoff_done"),
            "say_request_ms": self.ms("words_ready", "say_sent"),
            "say_headers_ms": self.ms("say_sent", "say_headers"),
            "last_voiced_to_say_headers_ms": self.ms("last_voiced", "say_headers"),
        }


@dataclass
class ClockOffset:
    """Brain clock minus app clock: the median of the last OFFSET_SAMPLES samples (D11).

    A sample is (app clock at send) against (brain clock at receive); it holds the one-way latency as well as the
    offset, so it is a bound until the app sends its round-trip samples."""

    samples: deque = field(default_factory=lambda: deque(maxlen=OFFSET_SAMPLES))

    def observe(self, app_s: float, brain_s: float) -> None:
        self.samples.append(brain_s - app_s)

    def value(self) -> float | None:
        return statistics.median(self.samples) if self.samples else None


def keep_row(data_dir: str | Path, clock: LineClock, offset: ClockOffset | None = None) -> dict:
    """Append the line's marks (relative to last_voiced, and absolute brain seconds) and derived ms; returns the row."""
    now = datetime.now().astimezone()
    day = now.strftime("%Y-%m-%d")
    base = clock.marks.get("last_voiced", min(clock.marks.values(), default=0.0))
    offset_s = offset.value() if offset is not None else None
    row = {
        "at": now.isoformat(timespec="milliseconds"),
        "marks_ms": {k: round((v - base) * 1000, 1) for k, v in clock.marks.items()},
        "marks_brain_s": dict(clock.marks),
        "clock_offset_ms": None if offset_s is None else round(offset_s * 1000, 1),
        **clock.derived(),
    }
    folder = Path(data_dir).expanduser() / "timing"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd = os.open(folder / f"{day}.jsonl", os.O_CREAT | os.O_WRONLY | os.O_APPEND, 0o600)
    with os.fdopen(fd, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(row) + "\n")
    return row
