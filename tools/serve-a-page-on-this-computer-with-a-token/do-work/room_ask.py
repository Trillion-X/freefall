"""Answer a spoken question about the newest recorded step without calling any model."""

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
