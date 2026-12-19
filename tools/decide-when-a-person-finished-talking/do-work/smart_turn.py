"""Semantic end-of-turn detection using Smart Turn v3.2 (BSD-2-Clause) with deterministic prosodic fallback.

Configuration is loaded from ``read-data/turn-detectors.json`` (no hardcoded model paths or thresholds).
When Smart Turn v3.2 ONNX weights are present in the local Hugging Face cache (or passed via ``model_path``)
and ``onnxruntime`` is installed, inference runs locally on CPU using Whisper log-mel features (matching
``pipecat-ai/smart-turn-v3``). When weights or ``onnxruntime`` are unavailable (e.g., offline/CI), the scorer
falls back to a deterministic numpy acoustic+prosodic estimator so callers never break, while reporting exact
backend and wall-clock ``latency_ms`` telemetry on every call.

Never downloads weights over the network.
"""

from __future__ import annotations

import json
import math
import os
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import numpy as np

try:
    import end_of_turn as _eot
except ImportError:  # pragma: no cover - package import fallback
    from . import end_of_turn as _eot

DEFAULT_CONFIG_PATH = Path(__file__).resolve().parents[1] / "read-data" / "turn-detectors.json"


def load_turn_detectors_config(config_path: str | Path | None = None) -> dict[str, Any]:
    """Load the DATA config for turn detectors from ``read-data/turn-detectors.json``."""
    path = Path(config_path) if config_path is not None else DEFAULT_CONFIG_PATH
    return json.loads(path.read_text(encoding="utf-8"))


def _deep_merge(base: dict[str, Any], override: dict[str, Any] | None) -> dict[str, Any]:
    merged: dict[str, Any] = dict(base)
    if not override:
        return merged
    for key, value in override.items():
        if isinstance(value, dict) and isinstance(merged.get(key), dict):
            merged[key] = _deep_merge(merged[key], value)
        else:
            merged[key] = value
    return merged


def _find_cached_onnx(repo: str, filename: str, revision: str | None = None) -> Path:
    """Locate a cached Smart Turn ONNX file without touching the network."""
    if revision:
        try:
            return _eot._cached(repo, filename, revision)
        except _eot.TurnModelMissing:
            pass
    hub = Path(
        os.environ.get("HF_HUB_CACHE")
        or Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub"
    )
    snapshots_dir = hub / f"models--{repo.replace('/', '--')}" / "snapshots"
    if snapshots_dir.is_dir():
        for snap in sorted(snapshots_dir.iterdir(), reverse=True):
            candidate = snap / filename
            if candidate.is_file():
                return candidate
    rev_note = f" at {revision}" if revision else ""
    raise _eot.TurnModelMissing(f"the smart-turn model {repo} {filename}{rev_note} is not in {hub}")


def _resample_linear(samples: np.ndarray, src_rate: int, dst_rate: int) -> np.ndarray:
    if src_rate == dst_rate or len(samples) == 0:
        return samples.astype(np.float32, copy=False)
    dst_len = max(1, int(round(len(samples) * dst_rate / src_rate)))
    xp = np.linspace(0.0, 1.0, num=len(samples), endpoint=False)
    x = np.linspace(0.0, 1.0, num=dst_len, endpoint=False)
    return np.interp(x, xp, samples).astype(np.float32)


def _pcm16_to_float32(pcm: bytes) -> np.ndarray:
    usable = len(pcm) - (len(pcm) % 2)
    if usable <= 0:
        return np.zeros(0, dtype=np.float32)
    return np.frombuffer(pcm[:usable], dtype="<i2").astype(np.float32) / 32768.0


def _sigmoid(x: float) -> float:
    if x >= 0:
        z = math.exp(-min(x, 60.0))
        return 1.0 / (1.0 + z)
    z = math.exp(max(x, -60.0))
    return z / (1.0 + z)


@dataclass
class SmartTurnResult:
    probability: float
    finished: bool
    backend: str  # "onnx" or "prosodic_fallback"
    latency_ms: float
    model: str
    threshold: float
    features: dict[str, float] = field(default_factory=dict)


@dataclass
class SmartTurnStats:
    calls: int = 0
    onnx_calls: int = 0
    fallback_calls: int = 0
    finished_count: int = 0
    total_latency_ms: float = 0.0
    last_latency_ms: float = 0.0

    @property
    def avg_latency_ms(self) -> float:
        return self.total_latency_ms / self.calls if self.calls else 0.0


class SmartTurnScorer:
    """Semantic end-of-turn scorer backed by Smart Turn v3.2 ONNX with deterministic prosodic fallback.

    Exposes the same ``rate``, ``samples``, ``above``, ``ask_after_ms``, ``chance_samples(x)``, and
    ``finished_samples(x)`` interface as ``end_of_turn.Turn``, plus ``score_samples(x)`` and
    ``score_pcm16(pcm, rate)`` returning full ``SmartTurnResult`` telemetry.
    """

    def __init__(
        self,
        entry: dict[str, Any] | None = None,
        *,
        ask_floor_ms: int | None = None,
        allow_fallback: bool = True,
        model_path: str | Path | None = None,
        config_path: str | Path | None = None,
    ):
        defaults = load_turn_detectors_config(config_path)["smart_turn"]
        cfg = _deep_merge(defaults, entry)
        self.config = cfg
        self.model = str(cfg["model"])
        self.file = str(cfg["file"])
        self.revision = str(cfg.get("revision") or "")
        self.rate = int(cfg["rate"])
        self.seconds = float(cfg["seconds"])
        self.samples = int(self.seconds * self.rate)
        self.above = float(cfg["finished_above"])
        floor = int(cfg.get("ask_floor_ms", 200)) if ask_floor_ms is None else int(ask_floor_ms)
        self.ask_after_ms = tuple(
            sorted(q for q in (int(p) for p in cfg.get("ask_after_quiet_ms", (200,))) if q >= floor)
        )
        self.fallback_cfg = dict(cfg.get("fallback", {}))
        self.filters = _eot._mel_filters(self.rate)
        self.stats = SmartTurnStats()
        self.session = None
        self.input: str | None = None
        self.backend = "prosodic_fallback"
        self.fallback_reason: str | None = None
        self.model_path: Path | None = None

        self._init_onnx(model_path=model_path, allow_fallback=allow_fallback, threads=int(cfg.get("onnx_threads", 1)))

    def _init_onnx(self, *, model_path: str | Path | None, allow_fallback: bool, threads: int) -> None:
        try:
            import onnxruntime as ort
        except ImportError as exc:
            if not allow_fallback:
                raise _eot.TurnModelMissing("smart-turn ONNX requires onnxruntime") from exc
            self.fallback_reason = f"onnxruntime unavailable ({exc})"
            return

        try:
            if model_path is not None:
                resolved = Path(model_path)
                if not resolved.is_file():
                    raise _eot.TurnModelMissing(f"smart-turn model file not found: {resolved}")
            else:
                resolved = _find_cached_onnx(self.model, self.file, self.revision or None)
            so = ort.SessionOptions()
            so.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
            so.inter_op_num_threads = 1
            so.intra_op_num_threads = max(1, threads)
            so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
            self.session = ort.InferenceSession(str(resolved), sess_options=so, providers=["CPUExecutionProvider"])
            self.input = self.session.get_inputs()[0].name
            self.model_path = resolved
            self.backend = "onnx"
            self.fallback_reason = None
        except Exception as exc:
            if not allow_fallback:
                if isinstance(exc, _eot.TurnModelMissing):
                    raise
                raise _eot.TurnModelMissing(f"failed to load smart-turn ONNX model: {exc}") from exc
            self.session = None
            self.input = None
            self.backend = "prosodic_fallback"
            self.fallback_reason = str(exc)

    def _score_onnx(self, x: np.ndarray) -> tuple[float, dict[str, float]]:
        clipped = x[-self.samples :]
        padded = np.concatenate([np.zeros(self.samples - len(clipped), dtype=np.float32), clipped.astype(np.float32)])
        feats = _eot.log_mel(padded, self.rate, self.filters)[None]
        raw = self.session.run(None, {self.input: feats})[0]
        prob = float(np.clip(raw.reshape(-1)[0], 0.0, 1.0))
        return prob, {
            "window_samples": float(self.samples),
            "input_samples": float(len(clipped)),
            "mel_frames": float(feats.shape[-1]),
        }

    def _score_prosodic_fallback(self, x: np.ndarray) -> tuple[float, dict[str, float]]:
        fb = self.fallback_cfg
        frame_ms = int(fb.get("frame_ms", 10))
        frame_len = max(1, int(self.rate * frame_ms / 1000))
        speech_floor = float(fb.get("speech_rms_floor", 0.015))
        quiet_ceiling = float(fb.get("quiet_rms_ceiling", 0.008))
        min_speech_ms = float(fb.get("min_speech_ms", 160))
        target_quiet_ms = max(1.0, float(fb.get("target_quiet_ms", 200)))
        terminal_window_ms = float(fb.get("terminal_window_ms", 240))
        weights = fb.get("weights", {})

        clipped = x[-self.samples :].astype(np.float32, copy=False)
        n_frames = len(clipped) // frame_len
        if n_frames == 0:
            return _sigmoid(-4.0), {
                "speech_ms": 0.0,
                "trailing_quiet_ms": 0.0,
                "energy_fall": 0.0,
                "zcr_drop": 0.0,
            }

        frames = clipped[: n_frames * frame_len].reshape(n_frames, frame_len)
        rms = np.sqrt(np.mean(frames * frames, axis=1) + 1e-12)
        signs = np.signbit(frames)
        zcr = np.mean(signs[:, 1:] != signs[:, :-1], axis=1) if frame_len > 1 else np.zeros(n_frames, dtype=np.float32)

        voiced_idx = np.flatnonzero(rms >= speech_floor)
        speech_ms = float(len(voiced_idx) * frame_ms)

        trailing_quiet_frames = 0
        for val in rms[::-1]:
            if val <= quiet_ceiling:
                trailing_quiet_frames += 1
            else:
                break
        trailing_quiet_ms = float(trailing_quiet_frames * frame_ms)

        if speech_ms < min_speech_ms or len(voiced_idx) == 0:
            return _sigmoid(-3.0), {
                "speech_ms": speech_ms,
                "trailing_quiet_ms": trailing_quiet_ms,
                "energy_fall": 0.0,
                "zcr_drop": 0.0,
            }

        first_v = int(voiced_idx[0])
        last_v = int(voiced_idx[-1])
        active_rms = rms[first_v : last_v + 1]
        active_zcr = zcr[first_v : last_v + 1]
        term_frames = max(1, min(len(active_rms) // 2, int(round(terminal_window_ms / frame_ms))))

        if len(active_rms) > term_frames:
            body_rms = float(np.mean(active_rms[:-term_frames]))
            term_rms = float(np.mean(active_rms[-term_frames:]))
            energy_fall = float(np.clip((body_rms - term_rms) / max(body_rms, 1e-6), -1.0, 1.0))

            body_zcr = float(np.mean(active_zcr[:-term_frames]))
            term_zcr = float(np.mean(active_zcr[-term_frames:]))
            zcr_drop = float(np.clip((body_zcr - term_zcr) / max(body_zcr, 1e-3), -1.0, 1.0))
        else:
            energy_fall = 0.0
            zcr_drop = 0.0

        quiet_ratio = min(1.5, trailing_quiet_ms / target_quiet_ms)
        duration_bonus = min(1.0, speech_ms / 1000.0)

        logit = (
            float(weights.get("bias", -1.35))
            + float(weights.get("trailing_quiet", 2.1)) * quiet_ratio
            + float(weights.get("energy_fall", 1.15)) * energy_fall
            + float(weights.get("zcr_drop", 0.45)) * zcr_drop
            + float(weights.get("duration_bonus", 0.4)) * duration_bonus
        )
        prob = _sigmoid(logit)
        return prob, {
            "speech_ms": speech_ms,
            "trailing_quiet_ms": trailing_quiet_ms,
            "energy_fall": energy_fall,
            "zcr_drop": zcr_drop,
            "quiet_ratio": quiet_ratio,
        }

    def score_samples(self, x: np.ndarray) -> SmartTurnResult:
        """Score float32 samples at ``self.rate`` and return a ``SmartTurnResult`` with exact latency telemetry."""
        arr = np.asarray(x, dtype=np.float32).reshape(-1)
        t0 = time.perf_counter()
        if self.session is not None and self.input is not None:
            prob, features = self._score_onnx(arr)
            backend = "onnx"
        else:
            prob, features = self._score_prosodic_fallback(arr)
            backend = "prosodic_fallback"
        latency_ms = (time.perf_counter() - t0) * 1000.0
        finished = prob > self.above

        self.stats.calls += 1
        if backend == "onnx":
            self.stats.onnx_calls += 1
        else:
            self.stats.fallback_calls += 1
        if finished:
            self.stats.finished_count += 1
        self.stats.total_latency_ms += latency_ms
        self.stats.last_latency_ms = latency_ms

        return SmartTurnResult(
            probability=prob,
            finished=finished,
            backend=backend,
            latency_ms=latency_ms,
            model=self.model,
            threshold=self.above,
            features=features,
        )

    def chance_samples(self, x: np.ndarray) -> float:
        return self.score_samples(x).probability

    def finished_samples(self, x: np.ndarray) -> bool:
        return self.score_samples(x).finished

    def score_pcm16(self, pcm: bytes, rate: int | None = None) -> SmartTurnResult:
        """Score mono PCM16 bytes (resampling linearly if ``rate`` differs from ``self.rate``)."""
        samples = _pcm16_to_float32(pcm)
        src_rate = self.rate if rate is None else int(rate)
        if src_rate != self.rate:
            samples = _resample_linear(samples, src_rate, self.rate)
        return self.score_samples(samples)

    def finished_pcm16(self, pcm: bytes, rate: int | None = None) -> bool:
        return self.score_pcm16(pcm, rate).finished
