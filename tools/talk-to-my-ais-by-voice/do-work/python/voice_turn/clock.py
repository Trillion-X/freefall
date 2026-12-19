"""Monotonic session clock, the six per-action clocks, and the per-line clock of spoken replies.

Line scope (V11.1): LineClock marks one spoken line on time.monotonic(), the same system clock in every process on
this Mac; ClockOffset holds the brain-minus-app clock offset (median of the last 32 samples, D11); keep_row writes one
row per spoken reply to data_dir/timing/<day>.jsonl (owner-only), with marks and derived ms, never words.

The six clocks for one action (all milliseconds):

  observation   frame captured -> request sent (age of the newest frame the
                model sees, includes encode time)
  transport     request sent -> response headers received
  inference     response headers -> first token of this command's line
                (for the first command of a turn this is time to first token)
  dispatch      line complete -> OS event posted (or mapped, in dry-run);
                includes the safety gate and any risk decision
  app_response  event posted -> first changed frame after it (screen reacted)
  feedback      that changed frame -> next planner request that includes it

`line_ms` (first token of the line -> newline) is also recorded because it
shows how long the model took to write the command itself.
"""

from __future__ import annotations

import json
import os
import statistics
import time
from collections import deque
from dataclasses import asdict, dataclass, field
from datetime import datetime
from pathlib import Path

CLOCKS = ("observation", "transport", "inference", "dispatch", "app_response", "feedback")


class SessionClock:
    """Seconds since session start on the monotonic clock."""

    def __init__(self) -> None:
        self.t0_mono = time.monotonic()
        self.t0_wall = time.time()

    def now(self) -> float:
        return time.monotonic() - self.t0_mono

    def from_mono(self, mono: float) -> float:
        return mono - self.t0_mono

    def wall(self, t: float) -> float:
        return self.t0_wall + t


def ms(a: float | None, b: float | None) -> float | None:
    if a is None or b is None:
        return None
    return round((b - a) * 1000.0, 1)


@dataclass
class ActionTiming:
    """Session-clock marks (seconds) for one command. Derived ms via clocks()."""

    turn: int
    index: int
    command: str
    frame_t: float | None = None
    request_t: float | None = None
    headers_t: float | None = None
    line_start_t: float | None = None
    line_done_t: float | None = None
    dispatched_t: float | None = None
    app_response_t: float | None = None
    feedback_t: float | None = None
    extra: dict = field(default_factory=dict)

    def clocks(self) -> dict[str, float | None]:
        headers = self.headers_t if self.headers_t is not None else self.request_t
        return {
            "observation": ms(self.frame_t, self.request_t),
            "transport": ms(self.request_t, self.headers_t),
            "inference": ms(headers, self.line_start_t),
            "dispatch": ms(self.line_done_t, self.dispatched_t),
            "app_response": ms(self.dispatched_t, self.app_response_t),
            "feedback": ms(self.app_response_t, self.feedback_t),
            "line": ms(self.line_start_t, self.line_done_t),
            "total": ms(self.frame_t, self.dispatched_t),
        }

    def format(self) -> str:
        c = self.clocks()

        def f(name: str, short: str) -> str:
            v = c[name]
            return f"{short}={'-' if v is None else f'{v:.0f}'}"

        return (
            " ".join(
                [
                    f("observation", "obs"),
                    f("transport", "net"),
                    f("inference", "inf"),
                    f("line", "line"),
                    f("dispatch", "disp"),
                    f("app_response", "app"),
                    f("feedback", "fb"),
                    f("total", "total"),
                ]
            )
            + " ms"
        )

    def to_dict(self) -> dict:
        d = asdict(self)
        d["clocks"] = self.clocks()
        return d


OFFSET_SAMPLES = 32  # D11: the offset is the median of the last 32 samples


@dataclass
class LineClock:
    marks: dict[str, float] = field(default_factory=dict)

    def mark(self, name: str, at: float | None = None) -> None:
        """The first time a mark is set it stands; a second call with the same name is ignored."""
        self.marks.setdefault(name, time.monotonic() if at is None else at)

    def ms(self, a: str, b: str) -> float | None:
        return ms(self.marks.get(a), self.marks.get(b))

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
