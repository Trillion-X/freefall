"""Has the person finished speaking: asked of the end-of-turn model the route row names.

The energy VAD (vad.py) can only wait: it ends a line after `hangover_ms` of quiet,
whether the person finished or paused to think. Here a model that hears how a line
ends (its pitch and pace, not only its loudness) is asked at each quiet point the
row lists (`ask_after_quiet_ms`, from the first quiet chunk on), and the first
"finished" ends the line. When it never says finished, the hangover still ends it.

The model is named only by the `turn` entry of the `answer-a-persons-message` row
in the answer routes file (config `answer_routes`, the Workshop's
tools/route-model-calls/src/model-routes.json): Hugging Face repo, file and
revision, read from the local Hugging Face cache, never downloaded here.
The model takes Whisper's log-mel features of the last `seconds` of sound, made
here with numpy (the same numbers as transformers' WhisperFeatureExtractor).
Needs onnxruntime (the local-stt extra).
"""

from __future__ import annotations

import json
import os
from importlib.resources import files
from pathlib import Path

import numpy as np

from . import sources

# The model is first asked after this much quiet (src/freefall/hearing.json `line_join.floor_quiet_ms`): a
# mid-sentence pause of a few hundred ms is not an end, so the route row's earlier points are never asked.
ASK_FLOOR_MS = int(json.loads(files("freefall").joinpath("hearing.json").read_text(encoding="utf-8"))["line_join"]["floor_quiet_ms"])

N_FFT = 400
HOP = 160
MELS = 80


class TurnModelMissing(RuntimeError):
    """The row names a turn model this computer cannot run. The message says why."""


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
    """One loaded end-of-turn model and the quiet points it is asked at."""

    def __init__(self, entry: dict):
        try:
            import onnxruntime as ort
        except ImportError as exc:
            raise TurnModelMissing("the end-of-turn model needs onnxruntime (the local-stt extra)") from exc
        try:
            self.rate = int(entry["rate"])
            self.samples = int(entry["seconds"] * self.rate)
            self.above = float(entry["finished_above"])
            self.ask_after_ms = tuple(sorted(q for q in (int(p) for p in entry["ask_after_quiet_ms"]) if q >= ASK_FLOOR_MS))
            path = _cached(entry["model"], entry["file"], entry["revision"])
        except (KeyError, TypeError, ValueError) as exc:
            raise TurnModelMissing(f"the turn entry of the answer row is incomplete ({exc})") from exc
        self.filters = _mel_filters(self.rate)
        self.session = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
        self.input = self.session.get_inputs()[0].name

    def chance(self, pcm: bytes, rate: int) -> float:
        """The model's chance that the line in `pcm` (PCM16 at `rate`) is finished."""
        x = (
            np.frombuffer(sources.resample(pcm[len(pcm) % 2 :], rate, self.rate), dtype=np.int16).astype(np.float32)
            / 32768
        )
        x = x[-self.samples :]
        x = np.concatenate([np.zeros(self.samples - len(x), dtype=np.float32), x])
        feats = log_mel(x, self.rate, self.filters)[None]
        return float(self.session.run(None, {self.input: feats})[0].reshape(-1)[0])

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
