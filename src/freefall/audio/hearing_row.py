"""Speech to text on this Mac, from the answer route row.

The model is the `hearing` entry of the `answer-a-persons-message` row in the answer routes file (config `answer_routes`;
the Workshop's tools/route-model-calls/src/model-routes.json). turn.py reads the same row. This file names no model:
`runner`, `model` and `revision` come from the row, and the files are read from the local Hugging Face cache. Nothing
is downloaded (HF_HUB_OFFLINE=1 is set, as tools/whisper-local-server/serve.py line 28 sets it).

The parakeet-mlx runner is serve.py's hearer (lines 52-73), moved into the brain. Measured for this row on this Mac:
49.8 ms p50 for a whole line (route row facts.hot_path.hearing, Dec 17 2026 12:00-12:45 AM CST).
"""

from __future__ import annotations

import asyncio
import json
import os
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

ROW = "answer-a-persons-message"
RATE = 16_000
RUNNERS = ("parakeet-mlx", "neural-engine")
# MLX arrays belong to the thread that made them and the GPU takes one job at a time (serve.py lines 34-36).
WORKER = ThreadPoolExecutor(max_workers=1, thread_name_prefix="hearing")
os.environ.setdefault("HF_HUB_OFFLINE", "1")


class HearingError(RuntimeError):
    """The hearing model cannot run. The message is for the user."""


def entry(routes_path: str) -> dict:
    """The `hearing` entry of the answer row in the routes file at `routes_path`; refuses, naming why, when it has none."""
    try:
        row = json.loads(Path(routes_path).expanduser().read_text(encoding="utf-8")).get(ROW)
    except (OSError, ValueError, AttributeError) as exc:
        raise HearingError(f"the answer routes file cannot be read: {type(exc).__name__}") from exc
    h = row.get("hearing") if isinstance(row, dict) else None
    if not isinstance(h, dict) or h.get("runner") not in RUNNERS or not h.get("model") or not h.get("revision"):
        raise HearingError(f"{ROW} in {routes_path} has no hearing entry with runner, model and revision")
    return h


def cache_dir(h: dict) -> Path:
    hub = Path(os.environ.get("HF_HUB_CACHE") or Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub")
    return hub / f"models--{h['model'].replace('/', '--')}"


def problem(h: dict) -> str | None:
    """Why the row's model cannot run here, or None. Checked once per process (the caller keeps the answer)."""
    if h["runner"] == "neural-engine":
        return None if h.get("url") else "the neural-engine hearing entry names no url"
    root = cache_dir(h)
    try:
        if (root / "refs" / "main").read_text(encoding="utf-8").strip() != h["revision"]:
            return f"the cached {h['model']} is not revision {h['revision']}"
    except OSError:
        return f"{h['model']} is not in the Hugging Face cache at {root}"
    for name, spec in (h.get("files") or {}).items():
        path = root / "snapshots" / h["revision"] / name
        if not path.is_file() or path.stat().st_size != spec["bytes"]:
            return f"{name} is missing or not {spec['bytes']} bytes under {path.parent}"
    return None


class _Hearer:
    """serve.py's hearer (lines 52-73) for the row's runner. Built and used only on WORKER."""

    def __init__(self, h: dict):
        try:
            import mlx.core as mx
            from parakeet_mlx import from_pretrained
            from parakeet_mlx.audio import get_logmel
        except ImportError as exc:
            raise HearingError("parakeet-mlx is not installed (pyproject.toml, local-stt extra)") from exc
        self._mx, self._logmel = mx, get_logmel
        self.model = from_pretrained(h["model"])
        self.hear(np.zeros(RATE, dtype=np.float32))  # load the weights once, at start (serve.py line 72)

    def hear(self, samples: np.ndarray) -> str:
        # Parakeet finds the language itself (serve.py line 61).
        return self.model.generate(self._logmel(self._mx.array(samples), self.model.preprocessor_config))[0].text.strip()


_hearer: _Hearer | None = None


def _neural_engine(h: dict, samples: np.ndarray) -> str:
    """POST one line as a 16 kHz mono WAV to the row's hearing server (tools/audio-transcription's
    hear-on-the-neural-engine answers POST /v1/audio/transcriptions with {"text": ...})."""
    import io
    import wave

    import httpx

    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((np.clip(samples, -1.0, 1.0) * 32767).astype(np.int16).tobytes())
    try:
        got = httpx.post(h["url"], files={"file": ("line.wav", buf.getvalue(), "audio/wav")}, timeout=h.get("wait_ms", 5000) / 1000)
        if got.status_code == 500 and got.json().get("error") == "invalidAudioData":
            return ""  # the server has no speech to hear (silence or a clip too short to read): no words, as the local runner
        got.raise_for_status()
        return got.json()["text"].strip()
    except (httpx.HTTPError, KeyError, ValueError) as exc:
        raise HearingError(f"the neural-engine hearing server did not answer ({type(exc).__name__})") from exc


def _hear(h: dict, samples: np.ndarray) -> str:
    global _hearer
    if h["runner"] == "neural-engine":
        return _neural_engine(h, samples)
    if _hearer is None:
        _hearer = _Hearer(h)
    return _hearer.hear(samples)


def _to_16k(pcm: bytes, rate: int) -> np.ndarray:
    """PCM16 mono at `rate` to float32 at 16 kHz (the resample of local_speech.py lines 349-354)."""
    wave = np.frombuffer(pcm[: len(pcm) // 2 * 2], np.int16).astype(np.float32) / 32768
    if rate != RATE and len(wave):
        at = np.arange(int(len(wave) * RATE / rate)) * rate / RATE
        wave = np.interp(at, np.arange(len(wave)), wave).astype(np.float32)
    return wave


class HearingTranscription:
    """The speech-to-text object stt.py makes for the spec `local`: the row's model, one utterance at a time."""

    def __init__(self, routes_path: str):
        self.h = entry(routes_path)
        self.name = f"{self.h['runner']}:{self.h['model']}"
        self.last_ms = 0.0
        self._why = problem(self.h)

    async def warm(self) -> None:
        if self._why:
            raise HearingError(self._why)
        await asyncio.get_running_loop().run_in_executor(WORKER, _hear, self.h, np.zeros(RATE // 10, np.float32))

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        wave = _to_16k(pcm, rate)
        if len(wave) < RATE // 10:
            return ""
        if self._why:
            raise HearingError(self._why)
        t0 = time.perf_counter()
        text = await asyncio.get_running_loop().run_in_executor(WORKER, _hear, self.h, wave)
        self.last_ms = (time.perf_counter() - t0) * 1000
        return text
