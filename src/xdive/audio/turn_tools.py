"""The turn-taking code, from canonical tool-registry tools/decide-when-a-person-finished-talking.

The tool holds the generic parts: the end-of-turn model runner (end_of_turn.py), the Smart Turn v3.2
semantic scorer (smart_turn.py), the Earlybird-29M streaming adapter (earlybird_stream.py), the
held-line join (line_join.py), the early transcript state machine (early_transcript.py), and their
DATA config (read-data/turn-detectors.json). Its files import each other by bare name, so its do-work
folder is placed on the import path here, once. xdive's own glue (the route row, the floor in
hearing.json, the level meter, the silence level, the speech-to-text choice) stays in turn.py,
early.py and session.py.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

from ..tools_root import root

TOOL_NAME = "decide-when-a-person-finished-talking"


def _registry_tool_dir() -> Path:
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    return reg / "tools" / TOOL_NAME


def tool_dir() -> Path:
    """Locate canonical decide-when-a-person-finished-talking in staged brain tools or the tool registry."""
    bundled = root() / TOOL_NAME
    if (bundled / "do-work" / "smart_turn.py").is_file():
        return bundled
    reg = _registry_tool_dir()
    if (reg / "do-work" / "smart_turn.py").is_file():
        return reg
    if (bundled / "do-work").is_dir():
        return bundled
    return reg


def config_path() -> Path | None:
    """Path to canonical read-data/turn-detectors.json when present."""
    candidate = tool_dir() / "read-data" / "turn-detectors.json"
    return candidate if candidate.is_file() else None


_DO_WORK = tool_dir() / "do-work"
if str(_DO_WORK) not in sys.path:
    sys.path.insert(0, str(_DO_WORK))

from early_transcript import EarlyStats, EarlyTranscriber  # noqa: E402
from end_of_turn import Turn, TurnModelMissing, _cached, _mel_filters, log_mel  # noqa: E402
from line_join import LineJoin  # noqa: E402

try:
    from smart_turn import (  # noqa: E402
        SmartTurnResult,
        SmartTurnScorer,
        SmartTurnStats,
        load_turn_detectors_config,
    )
except ImportError:  # pragma: no cover - bare checkout without tool-registry
    SmartTurnResult = None  # type: ignore[assignment]
    SmartTurnScorer = None  # type: ignore[assignment]
    SmartTurnStats = None  # type: ignore[assignment]
    load_turn_detectors_config = None  # type: ignore[assignment]

try:
    from earlybird_stream import (  # noqa: E402
        EarlybirdModelMissing,
        EarlybirdStats,
        EarlybirdStream,
        EarlybirdUpdate,
    )
except ImportError:  # pragma: no cover - bare checkout without tool-registry
    EarlybirdModelMissing = None  # type: ignore[assignment]
    EarlybirdStats = None  # type: ignore[assignment]
    EarlybirdStream = None  # type: ignore[assignment]
    EarlybirdUpdate = None  # type: ignore[assignment]

__all__ = [
    "EarlyStats",
    "EarlyTranscriber",
    "EarlybirdModelMissing",
    "EarlybirdStats",
    "EarlybirdStream",
    "EarlybirdUpdate",
    "LineJoin",
    "SmartTurnResult",
    "SmartTurnScorer",
    "SmartTurnStats",
    "TOOL_NAME",
    "Turn",
    "TurnModelMissing",
    "_cached",
    "_mel_filters",
    "config_path",
    "load_turn_detectors_config",
    "log_mel",
    "tool_dir",
]
