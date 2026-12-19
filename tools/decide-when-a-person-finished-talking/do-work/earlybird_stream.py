"""Predictive streaming speech-to-text adapter for Earlybird-29M (MIT, 16.8 MB, -90 ms lead).

Configuration is loaded from ``read-data/turn-detectors.json`` (no hardcoded model paths, chunk sizes,
or confidence thresholds). Audio is buffered into 80 ms steps (1280 samples at 16 kHz); each step produces
an ``EarlybirdUpdate`` containing:

- ``text``: transcript so far (including the word being spoken)
- ``words``: ``[(word, confidence), ...]``
- ``guess``: ``[(word, confidence), ...]`` predicted next words
- ``committed`` / ``committed_text``: emitted once ``min_confidence >= commit_confidence_threshold``
  (from DATA) and the hypothesis is stable for ``stable_steps_to_commit`` steps (or on ``finish()``).

Weights are read strictly from the local Hugging Face cache (or an explicit ``model_dir``) and are never
silently downloaded. When weights or optional dependencies (``torch``, ``transformers``, ``safetensors``)
are unavailable (e.g., offline/CI), the adapter falls back cleanly without breaking callers.
"""

from __future__ import annotations

import importlib.util
import os
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import numpy as np

try:
    import smart_turn as _st
except ImportError:  # pragma: no cover - package import fallback
    from . import smart_turn as _st


class EarlybirdModelMissing(RuntimeError):
    """The Earlybird-29M weights or runtime dependencies are not available on this computer."""


@dataclass
class EarlybirdUpdate:
    time_s: float
    text: str
    words: list[tuple[str, float]] = field(default_factory=list)
    guess: list[tuple[str, float]] = field(default_factory=list)
    min_confidence: float = 0.0
    committed: bool = False
    committed_text: str | None = None
    latency_ms: float = 0.0
    backend: str = "fallback"  # "earlybird" or "fallback"


@dataclass
class EarlybirdStats:
    chunks_fed: int = 0
    steps_decoded: int = 0
    early_commits: int = 0
    first_commit_audio_ms: float | None = None
    total_step_ms: float = 0.0
    last_step_ms: float = 0.0

    @property
    def avg_step_ms(self) -> float:
        return self.total_step_ms / self.steps_decoded if self.steps_decoded else 0.0


def _cached_earlybird_dir(
    repo: str,
    revision: str | None = None,
    required_files: list[str] | tuple[str, ...] = (),
) -> Path:
    """Find a locally cached Earlybird snapshot directory in the Hugging Face cache (never downloads)."""
    hub = Path(
        os.environ.get("HF_HUB_CACHE")
        or Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub"
    )
    snapshots = hub / f"models--{repo.replace('/', '--')}" / "snapshots"
    candidates: list[Path] = []
    if revision:
        candidates.append(snapshots / revision)
    if snapshots.is_dir():
        for snap in sorted(snapshots.iterdir(), reverse=True):
            if snap not in candidates:
                candidates.append(snap)
    for snap in candidates:
        if snap.is_dir() and all((snap / fname).is_file() for fname in required_files):
            return snap
    rev_note = f" at {revision}" if revision else ""
    raise EarlybirdModelMissing(f"Earlybird model {repo}{rev_note} is not cached in {hub}")


_LOADED_MODELS: dict[tuple[str, int], Any] = {}


def _load_earlybird_model(model_dir: Path, threads: int = 1) -> Any:
    """Load and cache Earlybird-29M from a local snapshot directory."""
    key = (str(model_dir.resolve()), int(threads))
    if key in _LOADED_MODELS:
        return _LOADED_MODELS[key]

    eb_py = model_dir / "earlybird.py"
    if not eb_py.is_file():
        raise EarlybirdModelMissing(f"earlybird.py not found in {model_dir}")

    spec = importlib.util.spec_from_file_location("_earlybird_runtime", eb_py)
    if spec is None or spec.loader is None:
        raise EarlybirdModelMissing(f"unable to load earlybird.py from {eb_py}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    model = mod.Earlybird.from_pretrained(str(model_dir), threads=threads)
    _LOADED_MODELS[key] = model
    return model


def _normalize_fallback_output(
    raw: Any,
) -> tuple[str, list[tuple[str, float]], list[tuple[str, float]]]:
    if raw is None:
        return "", [], []
    if isinstance(raw, str):
        text = raw.strip()
        words = [(w, 1.0) for w in text.split()] if text else []
        return text, words, []
    if isinstance(raw, dict):
        text = str(raw.get("text") or "").strip()
        words = [(str(w), float(c)) for w, c in raw.get("words", [])]
        guess = [(str(w), float(c)) for w, c in raw.get("guess", [])]
        if not text and words:
            text = " ".join(w for w, _ in words)
        return text, words, guess
    if isinstance(raw, tuple) and len(raw) == 3:
        text, words, guess = raw
        return (
            str(text or "").strip(),
            [(str(w), float(c)) for w, c in (words or [])],
            [(str(w), float(c)) for w, c in (guess or [])],
        )
    raise TypeError(f"unsupported fallback_transcriber return type: {type(raw)!r}")


class EarlybirdStream:
    """Streaming predictive STT adapter for Earlybird-29M with DATA-driven early commit gating.

    Feed 16 kHz mono float32 audio via ``feed(samples)`` or raw PCM16 bytes via ``feed_pcm16(pcm, rate)``.
    Every completed 80 ms step yields an ``EarlybirdUpdate``. When Earlybird weights or runtime deps
    are absent and ``allow_fallback=True``, operates cleanly in fallback mode (using an optional
    ``fallback_transcriber`` callable if provided, else silent no-op updates).
    """

    def __init__(
        self,
        entry: dict[str, Any] | None = None,
        *,
        model_dir: str | Path | None = None,
        config_path: str | Path | None = None,
        allow_fallback: bool = True,
        on_update: Callable[[EarlybirdUpdate], None] | None = None,
        on_commit: Callable[[EarlybirdUpdate], None] | None = None,
        fallback_transcriber: Callable[[np.ndarray, int], Any] | None = None,
    ):
        defaults = _st.load_turn_detectors_config(config_path)["earlybird"]
        cfg = _st._deep_merge(defaults, entry)
        self.config = cfg
        self.model_name = str(cfg["model"])
        self.revision = str(cfg.get("revision") or "")
        self.required_files = tuple(cfg.get("required_files", ("earlybird.safetensors",)))
        self.rate = int(cfg["rate"])
        self.chunk_ms = int(cfg.get("chunk_ms", 80))
        self.chunk_samples = int(cfg.get("chunk_samples", round(self.rate * self.chunk_ms / 1000)))
        self.guess_words = int(cfg.get("guess_words", 2))
        self.commit_confidence_threshold = float(cfg.get("commit_confidence_threshold", 0.78))
        self.min_words_to_commit = int(cfg.get("min_words_to_commit", 1))
        self.stable_steps_to_commit = max(1, int(cfg.get("stable_steps_to_commit", 2)))
        self.predictive_lead_ms = int(cfg.get("predictive_lead_ms", 90))
        self.threads = int(cfg.get("threads", 1))
        self.tok_per_s = float(cfg.get("tok_per_s", 6.5))
        self.min_s = float(cfg.get("min_s", 0.24))

        self.on_update = on_update
        self.on_commit = on_commit
        self.fallback_transcriber = fallback_transcriber

        self.backend = "fallback"
        self.fallback_reason: str | None = None
        self.model_dir: Path | None = None
        self._eb_model: Any = None
        self._eb_stream: Any = None

        self._buf = np.zeros(0, dtype=np.float32)
        self._all_samples = np.zeros(0, dtype=np.float32)
        self._n_samples = 0
        self._last_text = ""
        self._stable_steps = 0
        self._last_committed_text: str | None = None
        self.latest_update: EarlybirdUpdate | None = None
        self.committed_transcript: str | None = None
        self.stats = EarlybirdStats()

        self._init_backend(model_dir=model_dir, allow_fallback=allow_fallback)

    def _init_backend(self, *, model_dir: str | Path | None, allow_fallback: bool) -> None:
        if self.fallback_transcriber is not None and model_dir is None:
            # Explicit injected fallback transcriber (tests or custom stream backend).
            self.backend = "fallback"
            self.fallback_reason = "custom fallback_transcriber supplied"
            return
        try:
            resolved = (
                Path(model_dir)
                if model_dir is not None
                else _cached_earlybird_dir(self.model_name, self.revision or None, self.required_files)
            )
            if not resolved.is_dir():
                raise EarlybirdModelMissing(f"Earlybird model directory not found: {resolved}")
            self._eb_model = _load_earlybird_model(resolved, threads=self.threads)
            self._eb_stream = self._new_eb_stream()
            self.model_dir = resolved
            self.backend = "earlybird"
            self.fallback_reason = None
        except Exception as exc:
            if not allow_fallback:
                if isinstance(exc, EarlybirdModelMissing):
                    raise
                raise EarlybirdModelMissing(f"failed to initialize Earlybird-29M: {exc}") from exc
            self._eb_model = None
            self._eb_stream = None
            self.backend = "fallback"
            self.fallback_reason = str(exc)

    def _new_eb_stream(self) -> Any:
        stream = self._eb_model.stream(guess=self.guess_words)
        if hasattr(stream, "tok_per_s"):
            stream.tok_per_s = self.tok_per_s
        if hasattr(stream, "min_s"):
            stream.min_s = self.min_s
        return stream

    def reset(self) -> None:
        """Reset streaming state for a new utterance without reloading model weights."""
        self._buf = np.zeros(0, dtype=np.float32)
        self._all_samples = np.zeros(0, dtype=np.float32)
        self._n_samples = 0
        self._last_text = ""
        self._stable_steps = 0
        self._last_committed_text = None
        self.latest_update = None
        self.committed_transcript = None
        self.stats = EarlybirdStats()
        if self._eb_model is not None:
            self._eb_stream = self._new_eb_stream()

    def _evaluate_commit(
        self,
        *,
        time_s: float,
        text: str,
        words: list[tuple[str, float]],
        guess: list[tuple[str, float]],
        latency_ms: float,
        is_final: bool,
    ) -> EarlybirdUpdate:
        cleaned = text.strip()
        min_conf = min((float(c) for _, c in words), default=0.0)
        if cleaned and cleaned == self._last_text:
            self._stable_steps += 1
        elif cleaned:
            self._last_text = cleaned
            self._stable_steps = 1
        else:
            self._last_text = ""
            self._stable_steps = 0

        stable_ok = is_final or self._stable_steps >= self.stable_steps_to_commit
        committed = bool(
            cleaned
            and len(words) >= self.min_words_to_commit
            and min_conf >= self.commit_confidence_threshold
            and stable_ok
        )
        committed_text = cleaned if committed else None

        update = EarlybirdUpdate(
            time_s=round(time_s, 3),
            text=cleaned,
            words=words,
            guess=guess,
            min_confidence=min_conf,
            committed=committed,
            committed_text=committed_text,
            latency_ms=latency_ms,
            backend=self.backend,
        )

        self.latest_update = update
        self.stats.steps_decoded += 1
        self.stats.total_step_ms += latency_ms
        self.stats.last_step_ms = latency_ms

        if committed and committed_text is not None:
            self.committed_transcript = committed_text
            if committed_text != self._last_committed_text:
                self._last_committed_text = committed_text
                self.stats.early_commits += 1
                if self.stats.first_commit_audio_ms is None:
                    self.stats.first_commit_audio_ms = round(time_s * 1000.0, 2)
                if self.on_commit is not None:
                    self.on_commit(update)

        if self.on_update is not None:
            self.on_update(update)
        return update

    def _run_step(self, chunk: np.ndarray, *, is_final: bool = False) -> EarlybirdUpdate:
        t0 = time.perf_counter()
        self._n_samples += len(chunk)
        if self._eb_stream is not None:
            if is_final:
                if len(chunk):
                    self._eb_stream.feed(chunk)
                raw = self._eb_stream.finish()
            else:
                updates = self._eb_stream.feed(chunk)
                raw = updates[-1] if updates else self._eb_stream.update()
            text = str(raw.text or "").strip()
            words = [(str(w), float(c)) for w, c in (raw.words or [])]
            guess = [(str(w), float(c)) for w, c in (raw.guess or [])]
            time_s = float(raw.time)
        else:
            if len(chunk):
                self._all_samples = np.concatenate([self._all_samples, chunk])
            time_s = self._n_samples / float(self.rate)
            if self.fallback_transcriber is not None:
                text, words, guess = _normalize_fallback_output(
                    self.fallback_transcriber(self._all_samples, self.rate)
                )
            else:
                text, words, guess = "", [], []
        latency_ms = (time.perf_counter() - t0) * 1000.0
        return self._evaluate_commit(
            time_s=time_s,
            text=text,
            words=words,
            guess=guess,
            latency_ms=latency_ms,
            is_final=is_final,
        )

    def feed(self, samples: np.ndarray) -> list[EarlybirdUpdate]:
        """Feed mono float32 audio at ``self.rate``; returns one ``EarlybirdUpdate`` per 80 ms step."""
        arr = np.asarray(samples, dtype=np.float32).reshape(-1)
        self.stats.chunks_fed += 1
        if len(arr) == 0:
            return []
        self._buf = np.concatenate([self._buf, arr])
        out: list[EarlybirdUpdate] = []
        step = self.chunk_samples
        while len(self._buf) >= step:
            chunk, self._buf = self._buf[:step], self._buf[step:]
            out.append(self._run_step(chunk, is_final=False))
        return out

    def feed_pcm16(self, pcm: bytes, rate: int | None = None) -> list[EarlybirdUpdate]:
        """Feed mono PCM16 bytes (resampling linearly when ``rate`` differs from ``self.rate``)."""
        samples = _st._pcm16_to_float32(pcm)
        src_rate = self.rate if rate is None else int(rate)
        if src_rate != self.rate:
            samples = _st._resample_linear(samples, src_rate, self.rate)
        return self.feed(samples)

    def finish(self) -> EarlybirdUpdate:
        """Flush any trailing audio shorter than one 80 ms chunk and return the final update."""
        rem = self._buf
        self._buf = np.zeros(0, dtype=np.float32)
        return self._run_step(rem, is_final=True)
