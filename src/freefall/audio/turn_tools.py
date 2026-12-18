"""The turn-taking code, from the copied tool tools/decide-when-a-person-finished-talking/do-work.

The tool holds the generic parts: the end-of-turn model runner (end_of_turn.py), the held-line join (line_join.py) and
the early transcript state machine (early_transcript.py). Its files import each other by bare name, so its do-work
folder is put on the import path here, once. Freefall's own glue (the route row, the floor in hearing.json, the level
meter, the silence level, the speech-to-text choice) stays in turn.py, early.py and session.py.
"""

from __future__ import annotations

import sys
from pathlib import Path

_DO_WORK = Path(__file__).resolve().parents[3] / "tools" / "decide-when-a-person-finished-talking" / "do-work"
if str(_DO_WORK) not in sys.path:
    sys.path.insert(0, str(_DO_WORK))

from early_transcript import EarlyStats, EarlyTranscriber  # noqa: E402
from end_of_turn import Turn, TurnModelMissing, _cached, log_mel  # noqa: E402
from line_join import LineJoin  # noqa: E402

__all__ = ["EarlyStats", "EarlyTranscriber", "LineJoin", "Turn", "TurnModelMissing", "_cached", "log_mel"]
