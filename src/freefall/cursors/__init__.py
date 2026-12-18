"""Freefall's glue for the cursor tool: the tool is tools/share-cursors-between-people-and-computers (a copy of the
registry tool; its code lives in the registry, and this copy is kept in step by tool:offer-changes-between-a-copied-tool-and-its-source).

This package adds nothing of its own: it puts the copy's do-work folder on the import path and re-exports the tool's
modules, so the act path and the hands-win check keep their imports (`from ..cursors import rows`).
"""

import sys
from pathlib import Path

_DO_WORK = Path(__file__).resolve().parents[3] / "tools" / "share-cursors-between-people-and-computers" / "do-work"
if str(_DO_WORK) not in sys.path:
    sys.path.insert(0, str(_DO_WORK))

import rows  # noqa: E402  the tool's row store (cursor rows)
import fingers  # noqa: E402  the tool's camera tracker
import sync  # noqa: E402  the tool's sender and receiver
