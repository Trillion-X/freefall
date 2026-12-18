"""The step history of an act room: one row per act run on this computer, kept in the person's own database table.

A row holds `at` (local time with its offset), `day`, `agent` (the AI whose pointer acted), `step` (the act as written),
`point` (x and y in screen points, or null for an act with no point), `outcome` ("done" or "refused"), `error` (the
refusal text, or "") and `reason` (why the step was taken, or ""). The database and table names are read from
read-data/step-log.json; no row is kept on disk.

Use: StepLog(runner) with runner = psql_runner(reader, helper, database). The runner takes one SQL string and returns
its text output; the caller supplies the held-value reader and the psql helper paths (the same ones the database's
held connection uses).
"""

from __future__ import annotations

import json
import subprocess
from datetime import datetime
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent / "read-data" / "step-log.json"


def load_data(path: Path = DATA) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def psql_runner(reader: Path, helper: Path, database: str):
    """A runner that reads the database's held password through the reader and runs one SQL string through psql."""

    def run(sql: str) -> str:
        held = subprocess.run(["sh", str(reader), "read", f"{database}-connection"], capture_output=True, check=True)
        done = subprocess.run(
            ["python3", "-I", str(helper), "psql", f"service={database}", "-X", "-v", "ON_ERROR_STOP=1", "-At", "-c", sql],
            input=held.stdout.decode('utf-8'), capture_output=True, text=True, check=False, timeout=60,
        )
        if done.returncode != 0:
            raise RuntimeError(done.stderr.strip()[:500] or f"psql exited {done.returncode}")
        return done.stdout

    return run


def lit(value) -> str:
    """One SQL literal. Strings are quoted with doubled single quotes; NUL characters are dropped."""
    if value is None:
        return "NULL"
    if isinstance(value, (int, float)):
        return repr(float(value)) if isinstance(value, float) else str(value)
    return "'" + str(value).replace("\x00", "").replace("'", "''") + "'"


class StepLog:
    def __init__(self, run_sql, data: dict | None = None):
        data = data or load_data()
        self.run_sql = run_sql
        self.table = data["table"]

    def keep(self, agent: str, step: str, point, outcome: str, error: str = "", reason: str = "") -> None:
        now = datetime.now().astimezone()
        x, y = (None, None) if point is None else (point[0], point[1])
        sql = (
            f"INSERT INTO {self.table} (at, day, agent, step, point_x, point_y, outcome, error, reason) VALUES ("
            f"{lit(now.isoformat(timespec='milliseconds'))}, {lit(now.strftime('%Y-%m-%d'))}, {lit(agent)}, {lit(step)}, "
            f"{lit(x)}, {lit(y)}, {lit(outcome)}, {lit(error or '')}, {lit(reason or '')})"
        )
        self.run_sql(sql)

    def read(self, day: str | None = None) -> list[dict]:
        """Every step row of `day` (default today, local), oldest first."""
        day = day or datetime.now().astimezone().strftime("%Y-%m-%d")
        text = self.run_sql(
            "SELECT coalesce(json_agg(r ORDER BY r.at), '[]'::json) FROM (SELECT at, agent, step, "
            "CASE WHEN point_x IS NULL THEN NULL ELSE json_build_array(point_x, point_y) END AS point, "
            f"outcome, error, reason FROM {self.table} WHERE day = {lit(day)}) r"
        )
        rows = json.loads(text.strip() or "[]")
        for row in rows:
            row["at"] = row["at"] if isinstance(row["at"], str) else str(row["at"])
        return rows
