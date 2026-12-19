"""Has the person finished speaking: the end-of-turn model, run on the last seconds of a line.

The energy VAD can only wait for quiet. This model hears how a line ends (its pitch and pace, not only its loudness)
and is asked at each quiet point the caller lists (`ask_after_quiet_ms`). The first "finished" ends the line.

Route-free: the caller hands Turn the model's entry (the answer route row's `turn` dict: `model`, `file`, `revision`,
`rate`, `seconds`, `finished_above`, `ask_after_quiet_ms`) and the floor below which no quiet point is asked. The model
file is read from the local Hugging Face cache, never downloaded. The input is Whisper's log-mel features of the last
`seconds` of samples, made with numpy (the same numbers as transformers' WhisperFeatureExtractor). Needs numpy and
onnxruntime. Samples are float32 in [-1, 1] at the model's rate; resampling is the caller's.
"""

from __future__ import annotations

import os
import time
from pathlib import Path
from typing import Any

import numpy as np

N_FFT = 400
HOP = 160
MELS = 80


class TurnModelMissing(RuntimeError):
    """The entry names a turn model this computer cannot run. The message says why."""


def _hz_to_mel(f):
    f = np.asarray(f, dtype=np.float64)
    step, lo_hz = 200.0 / 3, 1000.0
    return np.where(f >= lo_hz, lo_hz / step + np.log(np.maximum(f, 1e-10) / lo_hz) / (np.log(6.4) / 27), f / step)


def _mel_to_hz(m):
    m = np.asarray(m, dtype=np.float64)
    step, lo_hz = 200.0 / 3, 1000.0
    lo_mel = lo_hz / step
    return np.where(m >= lo_mel, lo_hz * np.exp(np.log(6.4) / 27 * (m - lo_mel)), m * step)


def _mel_filters(rate: int) -> np.ndarray:
    """Slaney-scale, Slaney-normalised triangles (the filters Whisper was trained with)."""
    bins = np.linspace(0, rate / 2, N_FFT // 2 + 1)
    edges = _mel_to_hz(np.linspace(_hz_to_mel(0.0), _hz_to_mel(rate / 2), MELS + 2))
    ramps = edges[:, None] - bins[None, :]
    widths = np.diff(edges)
    tri = np.maximum(0, np.minimum(-ramps[:-2] / widths[:-1, None], ramps[2:] / widths[1:, None]))
    return tri * (2.0 / (edges[2:] - edges[:-2]))[:, None]


def log_mel(x: np.ndarray, rate: int, filters: np.ndarray) -> np.ndarray:
    """Whisper log-mel of float samples, normalised to zero mean and unit variance first."""
    x = (x - x.mean()) / np.sqrt(x.var() + 1e-7)
    padded = np.pad(x, N_FFT // 2, mode="reflect")
    frames = 1 + (len(padded) - N_FFT) // HOP
    idx = np.arange(N_FFT)[None, :] + HOP * np.arange(frames)[:, None]
    window = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(N_FFT) / N_FFT)
    power = np.abs(np.fft.rfft(padded[idx] * window, axis=1)) ** 2
    mel = filters @ power[:-1].T
    spec = np.log10(np.maximum(mel, 1e-10))
    spec = np.maximum(spec, spec.max() - 8.0)
    return ((spec + 4.0) / 4.0).astype(np.float32)


def _cached(repo: str, file: str, revision: str) -> Path:
    hub = Path(
        os.environ.get("HF_HUB_CACHE")
        or Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub"
    )
    path = hub / f"models--{repo.replace('/', '--')}" / "snapshots" / revision / file
    if not path.is_file():
        raise TurnModelMissing(f"the end-of-turn model {repo} {file} at {revision} is not in {hub}")
    return path


class Turn:
    """One loaded end-of-turn model (or pluggable detector) and the quiet points it is asked at."""

    def __init__(
        self,
        entry: dict,
        ask_floor_ms: int,
        *,
        detector: Any = None,
        allow_fallback: bool = False,
    ):
        self.detector = detector
        if detector is not None:
            try:
                self.rate = int(entry.get("rate", getattr(detector, "rate", 16000)))
                seconds = float(entry.get("seconds", getattr(detector, "seconds", 8.0)))
                self.samples = int(seconds * self.rate)
                self.above = float(entry.get("finished_above", getattr(detector, "above", 0.5)))
                raw_points = entry.get("ask_after_quiet_ms", getattr(detector, "ask_after_ms", (200,)))
                self.ask_after_ms = tuple(sorted(q for q in (int(p) for p in raw_points) if q >= int(ask_floor_ms)))
            except (AttributeError, KeyError, TypeError, ValueError) as exc:
                raise TurnModelMissing(f"the turn entry of the answer row is incomplete ({exc})") from exc
            self.filters = _mel_filters(self.rate)
            self.session = getattr(detector, "session", None)
            self.input = getattr(detector, "input", None)
            self.model = str(entry.get("model", getattr(detector, "model", "pluggable")))
            return

        if allow_fallback:
            try:
                import smart_turn as _st
            except ImportError:  # pragma: no cover - package import fallback
                from . import smart_turn as _st

            scorer = _st.SmartTurnScorer(entry, ask_floor_ms=ask_floor_ms, allow_fallback=True)
            self.detector = scorer
            self.rate = scorer.rate
            self.samples = scorer.samples
            self.above = scorer.above
            self.ask_after_ms = scorer.ask_after_ms
            self.filters = scorer.filters
            self.session = scorer.session
            self.input = scorer.input
            self.model = scorer.model
            return

        try:
            import onnxruntime as ort
        except ImportError as exc:
            raise TurnModelMissing("the end-of-turn model needs onnxruntime (the local-stt extra)") from exc
        try:
            self.rate = int(entry["rate"])
            self.samples = int(entry["seconds"] * self.rate)
            self.above = float(entry["finished_above"])
            self.ask_after_ms = tuple(
                sorted(q for q in (int(p) for p in entry["ask_after_quiet_ms"]) if q >= int(ask_floor_ms))
            )
            path = _cached(entry["model"], entry["file"], entry["revision"])
        except (KeyError, TypeError, ValueError) as exc:
            raise TurnModelMissing(f"the turn entry of the answer row is incomplete ({exc})") from exc
        self.filters = _mel_filters(self.rate)
        self.session = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
        self.input = self.session.get_inputs()[0].name
        self.model = str(entry["model"])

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
        """Create a Turn backed by the DATA-driven Smart Turn v3.2 scorer in ``read-data/turn-detectors.json``."""
        try:
            import smart_turn as _st
        except ImportError:  # pragma: no cover - package import fallback
            from . import smart_turn as _st

        scorer = _st.SmartTurnScorer(
            entry=entry,
            ask_floor_ms=ask_floor_ms,
            allow_fallback=allow_fallback,
            model_path=model_path,
            config_path=config_path,
        )
        floor = int(scorer.config.get("ask_floor_ms", 200)) if ask_floor_ms is None else int(ask_floor_ms)
        return cls(scorer.config, floor, detector=scorer)

    def score_samples(self, x: np.ndarray) -> Any:
        """Return a ``SmartTurnResult`` with probability, finished verdict, backend, and exact latency_ms."""
        if self.detector is not None and hasattr(self.detector, "score_samples"):
            return self.detector.score_samples(x)
        try:
            import smart_turn as _st
        except ImportError:  # pragma: no cover - package import fallback
            from . import smart_turn as _st

        t0 = time.perf_counter()
        prob = self.chance_samples(x)
        latency_ms = (time.perf_counter() - t0) * 1000.0
        return _st.SmartTurnResult(
            probability=prob,
            finished=prob > self.above,
            backend="onnx" if self.session is not None else "custom",
            latency_ms=latency_ms,
            model=getattr(self, "model", "unknown"),
            threshold=self.above,
        )

    def chance_samples(self, x: np.ndarray) -> float:
        """The model's chance that the line `x` (float32 at self.rate) is finished. Only its last `seconds` count."""
        if self.detector is not None:
            return float(self.detector.chance_samples(x))
        x = x[-self.samples :]
        x = np.concatenate([np.zeros(self.samples - len(x), dtype=np.float32), x.astype(np.float32)])
        feats = log_mel(x, self.rate, self.filters)[None]
        return float(self.session.run(None, {self.input: feats})[0].reshape(-1)[0])

    def finished_samples(self, x: np.ndarray) -> bool:
        return self.chance_samples(x) > self.above
