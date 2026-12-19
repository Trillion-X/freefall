"""Store and read daily live-edit room comments (JSONL conversation rows with how='comment')."""

from __future__ import annotations

import json
import os
from datetime import datetime
from pathlib import Path
from typing import Callable

MAX_COMMENT = 2000


def _append_comment_row(data_dir: str | Path, words: str, recipient: str = "assistant") -> None:
    now = datetime.now().astimezone()
    folder = Path(data_dir).expanduser() / "conversation"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = folder / f"{now.strftime('%Y-%m-%d')}.jsonl"
    row = {
        "at": now.isoformat(timespec="milliseconds"),
        "who": "person",
        "to": recipient,
        "text": words,
        "how": "comment",
    }
    fd = os.open(path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(row, ensure_ascii=False) + "\n")


def keep_comment(
    data_dir: str | Path,
    text: str,
    *,
    keep_fn: Callable[[str | Path, str], None] | None = None,
    recipient: str = "assistant",
) -> None:
    words = text.strip()
    if not words:
        raise ValueError("a comment needs words")
    if len(words) > MAX_COMMENT:
        raise ValueError(f"a comment is at most {MAX_COMMENT} characters; this one is {len(words)}")
    if keep_fn is not None:
        keep_fn(data_dir, words)
    else:
        _append_comment_row(data_dir, words, recipient=recipient)


def read_comments(data_dir: str | Path, day: str | None = None) -> list[dict]:
    """Return comment rows of `day` (default today), oldest first."""
    day = day or datetime.now().astimezone().strftime("%Y-%m-%d")
    path = Path(data_dir).expanduser() / "conversation" / f"{day}.jsonl"
    if not path.exists():
        return []
    rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return [row for row in rows if row.get("how") == "comment"]
