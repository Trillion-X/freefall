"""Freefall's glue for the step log (tools/keep-a-step-log). The program keeps each act row in the person's database
table (read-data/step-log.json); this module only finds the copied tool through tools_root and gives it the
held-value reader and the psql helper."""

from __future__ import annotations

import importlib.util
import os
from pathlib import Path

from .. import tools_root

TOOL = "keep-a-step-log"
READER_ENV = "FREEFALL_HELD_VALUE_READER"
HELPER_ENV = "FREEFALL_HELD_PSQL_HELPER"


def _module(name: str):
    path = tools_root.root() / TOOL / "do-work" / name
    spec = importlib.util.spec_from_file_location(f"freefall_tool_{TOOL.replace('-', '_')}_{path.stem}", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def StepLog(data_dir=None):
    """A step log for this Freefall. data_dir is accepted for the callers that pass it; the rows live in the database."""
    reader, helper = os.environ.get(READER_ENV), os.environ.get(HELPER_ENV)
    if not reader or not helper:
        raise RuntimeError(f"the step log needs {READER_ENV} and {HELPER_ENV}: the held-value reader and the psql helper")
    program = _module("step_log.py")
    data = program.load_data(tools_root.root() / TOOL / "read-data" / "step-log.json")
    return program.StepLog(program.psql_runner(Path(reader), Path(helper), data["database"]), data)
