"""Has the person finished speaking: the end-of-turn model the answer route row names.

The model runner (log-mel, ONNX session, quiet-point schedule) is the copied tool's (turn_tools.py, which loads
tools/decide-when-a-person-finished-talking). This module keeps Freefall's part: the model entry is the `turn` key of
the `answer-a-persons-message` row in the answer routes file (config `answer_routes`); the quiet points are cut at the
floor in src/freefall/hearing.json; the audio is resampled with sources.resample before the model sees it.
"""

from __future__ import annotations

import json
from importlib.resources import files

import numpy as np

from . import sources
from .turn_tools import Turn as _Turn
from .turn_tools import TurnModelMissing  # noqa: F401  (session.py catches it from here)

# The model is first asked after this much quiet (src/freefall/hearing.json `line_join.floor_quiet_ms`): a
# mid-sentence pause of a few hundred ms is not an end, so the route row's earlier points are never asked.
ASK_FLOOR_MS = int(json.loads(files("freefall").joinpath("hearing.json").read_text(encoding="utf-8"))["line_join"]["floor_quiet_ms"])


class Turn(_Turn):
    def __init__(self, entry: dict):
        super().__init__(entry, ASK_FLOOR_MS)

    def chance(self, pcm: bytes, rate: int) -> float:
        """The model's chance that the line in `pcm` (PCM16 at `rate`) is finished."""
        x = np.frombuffer(sources.resample(pcm[len(pcm) % 2 :], rate, self.rate), dtype=np.int16).astype(np.float32)
        return self.chance_samples(x / 32768)

    def finished(self, pcm: bytes, rate: int) -> bool:
        return self.chance(pcm, rate) > self.above


_LOADED: dict[str, Turn] = {}


def from_row(row: dict | None) -> Turn | None:
    """The turn model the answer row names, loaded once per process, or None when the row names none."""
    entry = (row or {}).get("turn")
    if not isinstance(entry, dict):
        return None
    key = repr(sorted(entry.items()))
    if key not in _LOADED:
        _LOADED[key] = Turn(entry)
    return _LOADED[key]
