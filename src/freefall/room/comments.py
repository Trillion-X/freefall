"""A comment left on the live edit is the person's own line, kept the way every line the person says is kept.

It is one conversation row (server/conversation.py) with how="comment", so the seeds keeper reads it with the rest of
the person's lines. The room page lists the comments it finds in the day's conversation file.
"""

from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path

from ..server.conversation import PLANNER_NAME, Conversation

MAX_COMMENT = 2000


def keep_comment(data_dir: str | Path, text: str) -> None:
    words = text.strip()
    if not words:
        raise ValueError("a comment needs words")
    if len(words) > MAX_COMMENT:
        raise ValueError(f"a comment is at most {MAX_COMMENT} characters; this one is {len(words)}")
    Conversation(data_dir).keep("person", PLANNER_NAME, words, how="comment")


def read_comments(data_dir: str | Path, day: str | None = None) -> list[dict]:
    """The comment rows of `day` (default today), oldest first."""
    day = day or datetime.now().astimezone().strftime("%Y-%m-%d")
    path = Path(data_dir).expanduser() / "conversation" / f"{day}.jsonl"
    if not path.exists():
        return []
    rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return [row for row in rows if row.get("how") == "comment"]
