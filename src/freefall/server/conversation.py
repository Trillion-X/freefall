"""Every line the person says to Freefall, and every line Freefall says for an AI, is kept once as a row.

A row is one JSON line of data_dir/conversation/<day>.jsonl (owner-only, this Mac only):
`at` (local time with its offset), `session` (the file's day), `speaker` ("person" or "ai"), `name` (the AI that
said it, or the AI the person's line went to; "" when it went to none), `how` ("spoken"), `text` and `key`.

`key` is the BLAKE3 hex of the speaker and the words, case and runs of spaces folded (line_key). The same line heard
by two microphones within KEY_WINDOW_S seconds is one row: the second keep() returns False and writes nothing.

The person's words are kept the way every chat's are: the seeds keeper (keep-person-prompts-as-seeds.py in the
person's ai-command-center) reads these files as the `freefall` harness of its session-message-sources.json rows,
exactly as it reads a Claude Code or Codex transcript, so a spoken line becomes the same public.seeds row a typed one
does and every AI reads it there. Freefall is one more writer of that row, never a second store of it.
"""

from __future__ import annotations

import fcntl
import json
import os
from datetime import datetime
from pathlib import Path

import blake3

# The name the planner's own `say` lines go by in voices.set and in these rows.
PLANNER_NAME = "Freefall"
# Two microphones hear one line within about a second; 2 s leaves room and keeps a real repeat said later.
KEY_WINDOW_S = 2.0
# Rows of the day's file that keep() compares a new line with.
RECENT_ROWS = 200


def line_key(speaker: str, text: str) -> str:
    """BLAKE3 hex of the speaker and the words with case and runs of spaces folded."""
    folded = " ".join(text.lower().split())
    return blake3.blake3(f"{speaker}\n{folded}".encode("utf-8")).hexdigest()


def _same_line(line: str, key: str, now: datetime) -> bool:
    try:
        old = json.loads(line)
        return old.get("key") == key and abs(datetime.fromisoformat(old["at"]).timestamp() - now.timestamp()) < KEY_WINDOW_S
    except (ValueError, KeyError, TypeError):
        return False


class Conversation:
    def __init__(self, data_dir: str | Path):
        self.folder = Path(data_dir).expanduser() / "conversation"

    def keep(self, speaker: str, name: str | None, text: str, how: str = "spoken") -> bool:
        """Append one row; False when the same line was just kept (another microphone heard it).
        A failed write is reported on stderr and never stops the turn."""
        now = datetime.now().astimezone()
        day = now.strftime("%Y-%m-%d")
        key = line_key(speaker, text)
        row = dict(
            at=now.isoformat(timespec="milliseconds"),
            session=f"freefall-{day}",
            speaker=speaker,
            name=name or "",
            how=how,
            text=text,
            key=key,
        )
        try:
            self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            fd = os.open(self.folder / f"{day}.jsonl", os.O_CREAT | os.O_RDWR | os.O_APPEND, 0o600)
            with os.fdopen(fd, "a+", encoding="utf-8") as fh:
                fcntl.flock(fh.fileno(), fcntl.LOCK_EX)  # two Freefall processes write the same day file
                try:
                    fh.seek(0)
                    for line in fh.readlines()[-RECENT_ROWS:]:
                        if _same_line(line, key, now):
                            return False
                    fh.write(json.dumps(row, ensure_ascii=False) + "\n")
                    fh.flush()
                finally:
                    fcntl.flock(fh.fileno(), fcntl.LOCK_UN)
        except OSError as exc:
            print(f"[freefall] conversation row not kept: {type(exc).__name__}", flush=True)
            return False
        return True
