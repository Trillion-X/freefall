"""First-response timing rows: the data the speed rule reads (V37).

One JSON line per answered line, appended to `<data_dir>/timing/first-response.jsonl` (owner-only, local only, no
words stored). A row says the path it timed, the wall time it was written, and each stage in ms from the moment the
line's words were known: `first_sentence_ready_ms` (the answerer's first sentence in hand), `routed_ms` (the router's
verdict) and the line clock's marks (`last_voiced_to_say_headers_ms`, `words_ms`, `turn_ms`, `say_request_ms`).
A stage that did not finish is null. `first_sound_ms` is not in these rows yet: the first played sample is the
V11.1 clock, which this row does not read.
"""

from __future__ import annotations

import json
import os
from datetime import datetime
from pathlib import Path

PATH_ANSWER = "answer-a-persons-message"
FILE = "first-response.jsonl"


def write_row(data_dir: str | Path, path: str, **stages) -> dict:
    """Append one row and return it. `stages` are ms values or None, plus the router's choice as text."""
    folder = Path(data_dir) / "timing"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    row = {"path": path, "written_at": datetime.now().astimezone().isoformat(timespec="milliseconds"), **stages}
    fd = os.open(folder / FILE, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(row, ensure_ascii=False) + "\n")
    return row
