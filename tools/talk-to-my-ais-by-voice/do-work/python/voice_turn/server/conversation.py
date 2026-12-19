"""Every line the person says to an assistant, and every line spoken for an AI, is one row of the day's file.

A row is one JSON line of data_dir/conversation/<day>.jsonl (owner-only, this Mac only): `at` (local time with its
offset), `session` (the file's day), `speaker` ("person" or "ai"), `name` (the AI that said it, or the AI the
person's line went to; "" when none), `how` ("spoken"), `text`, and `audio` (the content identity of the line's
microphone samples, `1f:<hex>`, the owner's format in tools/content-identity; absent for lines spoken by an AI).

Downstream transcript readers consume these daily JSONL files, and the keeper keeps the person's
rows as public.seeds rows. The seed's dedup key (the same words from
two microphones give one seed) is made there, not here: this module only appends.
"""

from __future__ import annotations

import json
import os
from collections import deque
from datetime import datetime
from pathlib import Path

import blake3

# The name the planner's own `say` lines go by in voices.set and in these rows.
from .. import _runtime

PLANNER_NAME = _runtime.get("planner_name")


def audio_identity(pcm: bytes) -> str:
    """The content identity of exact microphone bytes: BLAKE3-256, written 1f:<hex> (tools/content-identity)."""
    return "1f:" + blake3.blake3(pcm).hexdigest()


class Conversation:
    def __init__(self, data_dir: str | Path):
        self.folder = Path(data_dir).expanduser() / "conversation"

    def _ring(self) -> deque[dict[str, str]]:
        ring = getattr(self, "_recent", None)
        if ring is None:
            ring = deque(maxlen=32)
            self._recent = ring
        return ring

    def keep(self, speaker: str, name: str | None, text: str, how: str = "spoken", audio: str | None = None) -> None:
        """Append one row; a failed write is reported on stderr and never stops the turn."""
        now = datetime.now().astimezone()
        day = now.strftime("%Y-%m-%d")
        row = dict(
            at=now.isoformat(timespec="milliseconds"),
            session=f"{_runtime.get('session_prefix')}-{day}",
            speaker=speaker,
            name=name or "",
            how=how,
            text=text,
        )
        if audio is not None:
            row["audio"] = audio
        self._ring().append({"speaker": speaker, "name": name or "", "text": text})
        try:
            self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            fd = os.open(self.folder / f"{day}.jsonl", os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
            with os.fdopen(fd, "a", encoding="utf-8") as fh:
                fh.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError as exc:
            print(f"{_runtime.get('log_prefix')} conversation row not kept: {type(exc).__name__}", flush=True)

    def recent(self, limit: int = 8) -> list[dict[str, str]]:
        """Return up to `limit` most recent conversation turns (in-memory ring, lazily seeded from today's file)."""
        if limit <= 0:
            return []
        ring = self._ring()
        if not ring and not getattr(self, "_loaded_from_disk", False):
            self._loaded_from_disk = True
            day = datetime.now().astimezone().strftime("%Y-%m-%d")
            path = self.folder / f"{day}.jsonl"
            try:
                if path.is_file():
                    with path.open("rb") as fh:
                        fh.seek(0, os.SEEK_END)
                        size = fh.tell()
                        fh.seek(max(0, size - 32768))
                        chunk = fh.read().decode("utf-8", errors="ignore")
                    for line in chunk.splitlines()[-limit:]:
                        try:
                            row = json.loads(line)
                        except ValueError:
                            continue
                        text = str(row.get("text") or "").strip()
                        speaker = str(row.get("speaker") or "").strip()
                        if text and speaker in ("person", "ai"):
                            ring.append(
                                {"speaker": speaker, "name": str(row.get("name") or ""), "text": text}
                            )
            except OSError:
                pass
        return list(ring)[-limit:]
