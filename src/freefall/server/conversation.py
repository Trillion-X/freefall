"""Every line the person says to Freefall, and every line Freefall says for an AI, is kept once as a row.

A row is one JSON line of data_dir/conversation/<day>.jsonl (owner-only, this Mac only):
`at` (local time with its offset), `session` (the file's day), `speaker` ("person" or "ai"), `name` (the AI that
said it, or the AI the person's line went to; "" when it went to none), `how` ("spoken") and `text`.

The person's words are kept the way every chat's are: the seeds keeper (keep-person-prompts-as-seeds.py in the
person's ai-command-center) reads these files as the `freefall` harness of its session-message-sources.json rows,
exactly as it reads a Claude Code or Codex transcript, so a spoken line becomes the same public.seeds row a typed one
does and every AI reads it there. Freefall is one more writer of that row, never a second store of it.
"""

from __future__ import annotations

import json
import os
from datetime import datetime
from pathlib import Path

# The name the planner's own `say` lines go by in voices.set and in these rows.
PLANNER_NAME = "Freefall"


class Conversation:
    def __init__(self, data_dir: str | Path):
        self.folder = Path(data_dir).expanduser() / "conversation"

    def keep(self, speaker: str, name: str | None, text: str, how: str = "spoken") -> None:
        """Append one row; a failed write is reported on stderr and never stops the turn."""
        now = datetime.now().astimezone()
        day = now.strftime("%Y-%m-%d")
        row = dict(
            at=now.isoformat(timespec="milliseconds"),
            session=f"freefall-{day}",
            speaker=speaker,
            name=name or "",
            how=how,
            text=text,
        )
        try:
            self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            fd = os.open(self.folder / f"{day}.jsonl", os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
            with os.fdopen(fd, "a", encoding="utf-8") as fh:
                fh.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError as exc:
            print(f"[freefall] conversation row not kept: {type(exc).__name__}", flush=True)
