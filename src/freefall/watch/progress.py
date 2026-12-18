"""The progress switch: whether Freefall speaks job progress, kept as one row in the data folder.

The row is `watch/progress.json` and holds `{"progress": true|false, "set_at": epoch, "by": words}`.
It is on when no row exists (the default). "stop progress" writes false and "progress on"
writes true, both said aloud by the person. Every progress line checks the row before it is
spoken, so a stop takes effect on the next event.
"""

from __future__ import annotations

import json
import re
import time
from pathlib import Path

ROW_NAME = "progress.json"
OFF_PHRASES = ("stop progress", "turn progress off")
ON_PHRASES = ("progress on", "start progress", "turn progress on")


def _row(data_dir: str | Path) -> Path:
    return Path(data_dir).expanduser() / "watch" / ROW_NAME


def is_on(data_dir: str | Path) -> bool:
    row = _row(data_dir)
    if not row.exists():
        return True
    return bool(json.loads(row.read_text(encoding="utf-8")).get("progress", True))


def set_on(data_dir: str | Path, on: bool, words: str) -> None:
    row = _row(data_dir)
    row.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    row.write_text(
        json.dumps({"progress": on, "set_at": time.time(), "by": words[:200]}, ensure_ascii=False),
        encoding="utf-8",
    )


def _normal(text: str) -> str:
    return " ".join(re.sub(r"[^a-z ]", " ", text.lower()).split())


def switch_in(text: str) -> bool | None:
    """True for a "progress on" line, False for "stop progress", None for any other words.

    The whole line must be the phrase (with an optional "please" or "now"), so a sentence
    such as "make progress on the report" never flips the switch."""
    words = _normal(text)
    for tail in ("", " please", " now"):
        if any(words == p + tail for p in OFF_PHRASES):
            return False
        if any(words == p + tail for p in ON_PHRASES):
            return True
    return None
