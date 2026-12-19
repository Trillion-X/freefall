"""Scripted decider for tests: answers come from a dict, calls are recorded."""

from __future__ import annotations

import asyncio
import json
import os
from typing import Any, Sequence

from .base import Answer, Frame, Question


class FakeDecider:
    name = "fake"

    def __init__(self, answers: dict[str, Any] | None = None, delay_s: float = 0.0):
        # name -> probability (predicate) | choice str (choice) | score float (score)
        self.answers = answers or {}
        self.delay_s = delay_s
        self.calls: list[dict[str, Any]] = []

    async def decide(
        self, questions: list[Question], *, text: str = "", images: Sequence[Frame] = (), state: dict | None = None
    ) -> list[Answer]:
        self.calls.append({"questions": [q.name for q in questions], "text": text, "images": len(images)})
        if self.delay_s:
            await asyncio.sleep(self.delay_s)
        out = []
        for q in questions:
            v = self.answers.get(q.name)
            a = Answer(q.name, q.kind, backend=self.name)
            if q.kind == "predicate":
                a.probability = 0.5 if v is None else float(v)
            elif q.kind == "choice":
                a.choice = v if v is not None else (q.options or [None])[0]
            else:
                a.score = 0.0 if v is None else float(v)
            out.append(a)
        return out


def create(
    spec_rest: str,
    config: Any = None,
    *,
    answers_env: Sequence[str] = ("DECIDER_FAKE_ANSWERS",),
    delay_env: Sequence[str] = ("DECIDER_FAKE_DECIDE_MS",),
) -> FakeDecider:
    """Offline benchmarks can set answers/delay environment variables."""
    raw_answers = next((os.environ[k] for k in answers_env if os.environ.get(k)), "{}")
    raw_delay = next((os.environ[k] for k in delay_env if os.environ.get(k)), "0")
    return FakeDecider(json.loads(raw_answers), delay_s=float(raw_delay) / 1000)
