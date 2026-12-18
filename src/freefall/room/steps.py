"""The live edit room's step history: one row per act Freefall runs on this computer.

A row is one JSON line of data_dir/room/steps-<day>.jsonl: `at` (local time with its offset), `agent` (the AI whose
pointer acted, the one the cursor names), `step` (the act as the brain wrote it, Command.summary()), `point` ([x, y] in
screen points, or null for an act with no point such as typing), `outcome` ("done" or "refused") and `error` (the
refusal's text, or "" when the act ran).
"""

from __future__ import annotations

import json
import os
from datetime import datetime
from pathlib import Path


class StepLog:
    def __init__(self, data_dir: str | Path):
        self.folder = Path(data_dir).expanduser() / "room"

    def keep(
        self,
        agent: str,
        step: str,
        point: tuple[float, float] | None,
        outcome: str,
        error: str = "",
        reason: str = "",
    ) -> None:
        """Append one row; a failed write is reported on stdout and never stops the act."""
        now = datetime.now().astimezone()
        row = dict(
            at=now.isoformat(timespec="milliseconds"),
            agent=agent,
            step=step,
            point=None if point is None else [float(point[0]), float(point[1])],
            outcome=outcome,
            error=error or "",
            reason=reason or "",
        )
        try:
            self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            fd = os.open(self.folder / f"steps-{now:%Y-%m-%d}.jsonl", os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
            with os.fdopen(fd, "a", encoding="utf-8") as fh:
                fh.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError as exc:
            print(f"[freefall] step row not kept: {type(exc).__name__}", flush=True)

    def read(self, day: str | None = None) -> list[dict]:
        """Every step row of `day` (default today), oldest first."""
        day = day or datetime.now().astimezone().strftime("%Y-%m-%d")
        path = self.folder / f"steps-{day}.jsonl"
        if not path.exists():
            return []
        return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
