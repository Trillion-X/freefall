"""Freefall's glue for the step log (tools/keep-a-step-log). The program keeps each act row in the person's database
table (read-data/step-log.json). This module supplies its run_sql: the held connection's password comes from the vault
reader this computer's run-sql settings name (held_value_reader), and the SQL runs through the copied helper
tools/run-sql-in-my-database/do-work/with-the-held-password.py. Both are found through tools_root."""

from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
from pathlib import Path

from .. import tools_root

STEP_LOG = "keep-a-step-log"
RUN_SQL = "run-sql-in-my-database"
RUN_SQL_SETTINGS = Path(os.path.expanduser("~/.config/run-sql-in-my-database/settings.json"))


def _program():
    path = tools_root.root() / STEP_LOG / "do-work" / "step_log.py"
    spec = importlib.util.spec_from_file_location("freefall_tool_step_log", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _reader_words() -> list[str]:
    words = json.loads(RUN_SQL_SETTINGS.read_text(encoding="utf-8")).get("held_value_reader")
    if not isinstance(words, list) or not words:
        raise RuntimeError(f"{RUN_SQL_SETTINGS} names no held_value_reader")
    return [str(word) for word in words]


def _run_sql(database: str):
    helper = tools_root.root() / RUN_SQL / "do-work" / "with-the-held-password.py"

    def run(sql: str) -> str:
        held = subprocess.run(_reader_words() + ["read", f"{database}-connection"], capture_output=True, check=True)
        done = subprocess.run(
            [sys.executable, "-I", str(helper), "psql", f"service={database}", "-X", "-v", "ON_ERROR_STOP=1", "-At", "-c", sql],
            input=held.stdout.decode("utf-8"), capture_output=True, text=True, check=False, timeout=60,
        )
        if done.returncode != 0:
            raise RuntimeError(done.stderr.strip()[:500] or f"psql exited {done.returncode}")
        return done.stdout

    return run


def StepLog(data_dir=None):
    """A step log for this Freefall. data_dir is accepted for the callers that pass it; the rows live in the database."""
    program = _program()
    data = program.load_data(tools_root.root() / STEP_LOG / "read-data" / "step-log.json")
    return program.StepLog(_run_sql(data["database"]), data)
