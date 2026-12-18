"""Answers a question about the step the cursor is on, from the step rows of the day. No model is called.

answer(question, rows) returns the words to speak and the point the cursor should go to: the newest row's point.
A question with why or reason in it gets the reason written with that step; any other question gets the step, its
time and its outcome (and the refusal text when it was refused). The spoken path passes each heard question here
while the room is open, speaks text, and moves the cursor to point.
"""

from __future__ import annotations

import re
from datetime import datetime

WHY = re.compile(r"\b(why|reason|because)\b", re.IGNORECASE)


def _clock(at: str) -> str:
    try:
        return datetime.fromisoformat(at).astimezone().strftime("%I:%M:%S %p %Z")
    except ValueError:
        return at


def answer(question: str, rows: list[dict]) -> dict:
    if not rows:
        return dict(text="No step has run yet today, so there is no step to tell you about.", point=None)
    last = rows[-1]
    when = _clock(last["at"])
    if last["outcome"] == "refused":
        text = f"At {when} I tried {last['step']}. It was refused: {last['error']}."
    else:
        text = f"At {when} I ran {last['step']}."
    if WHY.search(question or ""):
        text += f" Why: {last['reason'].rstrip('.')}." if last.get("reason") else " No reason was written with that step."
    point = None if last["point"] is None else (last["point"][0], last["point"][1])
    return dict(text=text, point=point, step_at=last["at"])
