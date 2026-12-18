"""Has the person finished speaking: the end-of-turn model (Smart Turn v3.2 with prosodic fallback).

The model runner (log-mel, ONNX session, SmartTurnScorer, prosodic fallback, quiet-point schedule)
is the canonical registry tool's (turn_tools.py -> tools/decide-when-a-person-finished-talking).
This module keeps xdive's thin glue: the model entry is the `turn` key of the `answer-a-persons-message`
row in the answer routes file (config `answer_routes`) or the DATA defaults in `read-data/turn-detectors.json`;
the quiet points are cut at the floor in src/xdive/hearing.json; the audio is resampled with
sources.resample before the model sees it.
"""

from __future__ import annotations

import json
from importlib.resources import files
from pathlib import Path
from typing import Any

import numpy as np

from . import sources
from .turn_tools import (  # noqa: F401
    SmartTurnResult,
    SmartTurnScorer,
    SmartTurnStats,
    TurnModelMissing,
    _mel_filters,
    load_turn_detectors_config,
    log_mel,
)
from .turn_tools import Turn as _Turn

# The model is first asked after this much quiet (src/xdive/hearing.json `line_join.floor_quiet_ms`): a
# mid-sentence pause of a few hundred ms is not an end, so the route row's earlier points are never asked.
ASK_FLOOR_MS = int(
    json.loads(files("xdive").joinpath("hearing.json").read_text(encoding="utf-8"))["line_join"]["floor_quiet_ms"]
)


class Turn(_Turn):
    def __init__(self, entry: dict, *, detector: Any = None, allow_fallback: bool = False):
        if detector is not None or allow_fallback:
            super().__init__(entry, ASK_FLOOR_MS, detector=detector, allow_fallback=allow_fallback)
        else:
            super().__init__(entry, ASK_FLOOR_MS)

    @classmethod
    def from_config(
        cls,
        config_path: str | Path | None = None,
        *,
        entry: dict | None = None,
        ask_floor_ms: int | None = None,
        allow_fallback: bool = True,
        model_path: str | Path | None = None,
    ) -> Turn:
        """Create a Turn backed by canonical SmartTurnScorer (ONNX when cached, prosodic fallback offline)."""
        if SmartTurnScorer is None:
            raise TurnModelMissing("canonical smart_turn module is unavailable in tools or FREEFALL_TOOL_REGISTRY")
        floor = ASK_FLOOR_MS if ask_floor_ms is None else int(ask_floor_ms)
        scorer = SmartTurnScorer(
            entry=entry,
            ask_floor_ms=floor,
            allow_fallback=allow_fallback,
            model_path=model_path,
            config_path=config_path,
        )
        return cls(scorer.config, detector=scorer)

    @property
    def backend(self) -> str:
        det = getattr(self, "detector", None)
        if det is not None and hasattr(det, "backend"):
            return str(det.backend)
        return "onnx" if getattr(self, "session", None) is not None else "custom"

    def _pcm_to_samples(self, pcm: bytes, rate: int) -> np.ndarray:
        x = np.frombuffer(sources.resample(pcm[len(pcm) % 2 :], rate, self.rate), dtype=np.int16).astype(np.float32)
        return x / 32768.0

    def score(self, pcm: bytes, rate: int) -> Any:
        """Score PCM16 audio and return SmartTurnResult telemetry (probability, finished, backend, latency_ms)."""
        return self.score_samples(self._pcm_to_samples(pcm, rate))

    def chance(self, pcm: bytes, rate: int) -> float:
        """The model's chance that the line in `pcm` (PCM16 at `rate`) is finished."""
        return self.chance_samples(self._pcm_to_samples(pcm, rate))

    def finished(self, pcm: bytes, rate: int) -> bool:
        return self.chance(pcm, rate) > self.above


_LOADED: dict[tuple[str, bool], Turn] = {}


def from_row(row: dict | None, *, allow_fallback: bool = False) -> Turn | None:
    """The turn model the answer row names, loaded once per process, or None when the row names none."""
    entry = (row or {}).get("turn")
    if not isinstance(entry, dict):
        return None
    key = (repr(sorted(entry.items())), bool(allow_fallback))
    if key not in _LOADED:
        if allow_fallback and SmartTurnScorer is not None:
            _LOADED[key] = Turn.from_config(entry=entry, allow_fallback=True)
        else:
            _LOADED[key] = Turn(entry)
    return _LOADED[key]


def default_turn(
    *,
    allow_fallback: bool = True,
    config_path: str | Path | None = None,
    model_path: str | Path | None = None,
) -> Turn | None:
    """Auto-detect Smart Turn v3.2 from canonical turn-detectors.json (zero breakage when offline/CI)."""
    key = (f"default:{config_path or ''}:{model_path or ''}", bool(allow_fallback))
    if key not in _LOADED:
        try:
            _LOADED[key] = Turn.from_config(
                config_path=config_path,
                allow_fallback=allow_fallback,
                model_path=model_path,
            )
        except TurnModelMissing:
            if not allow_fallback:
                raise
            return None
    return _LOADED[key]
