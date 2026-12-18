"""Speech to text on this Mac, from the answer route row.

The model is the `hearing` list of the `answer-a-persons-message` row in the answer routes file (config `answer_routes`;
the copied row is tool-registry tools/route-model-calls/src/model-routes.json). turn.py reads the same row. This file
names no model: each entry's `runner`, `model` and `revision` come from the row. The entries are tried in the row's
order; the first one that answers gives the words, and every answer logs one line naming the row that answered.

Runners:
- `neural-engine`: a local server (tools/audio-transcription hear-on-the-neural-engine, FluidAudio) that the brain
  starts and keeps up (freefall.audio.neural_engine). Its `serve` names the binary and its arguments.
- `parakeet-mlx`: serve.py's hearer (lines 52-73), in-process, from the Hugging Face cache. Nothing is downloaded
  (HF_HUB_OFFLINE=1 is set, as tools/whisper-local-server/serve.py line 28 sets it).
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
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


def entries(routes_path: str) -> list[dict]:
    """The `hearing` list of the answer row in the routes file at `routes_path`, in the row's order. Refuses, naming
    why, when the row has none or an entry is incomplete."""
    try:
        row = json.loads(Path(routes_path).expanduser().read_text(encoding="utf-8")).get(ROW)
    except (OSError, ValueError, AttributeError) as exc:
        raise HearingError(f"the answer routes file cannot be read: {type(exc).__name__}") from exc
    hs = row.get("hearing") if isinstance(row, dict) else None
    if not isinstance(hs, list) or not hs:
        raise HearingError(f"{ROW} in {routes_path} has no hearing list")
    for h in hs:
        if not isinstance(h, dict) or h.get("runner") not in RUNNERS or not h.get("model") or not h.get("revision"):
            raise HearingError(f"{ROW} in {routes_path} has a hearing entry without runner, model and revision")
        if h["runner"] == "neural-engine" and (not h.get("url") or not isinstance(h.get("serve"), dict)):
            raise HearingError(f"{ROW} in {routes_path}: a neural-engine entry needs url and serve")
    return hs


def cache_dir(h: dict) -> Path:
    hub = Path(os.environ.get("HF_HUB_CACHE") or Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface") / "hub")
    return hub / f"models--{h['model'].replace('/', '--')}"


def problem(h: dict) -> str | None:
    """Why an in-process row's model cannot run here, or None. A server entry is checked when it is used."""
    if h["runner"] == "neural-engine":
        return None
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
    """serve.py's hearer (lines 52-73) for the parakeet-mlx runner. Built and used only on WORKER."""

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


def _parakeet_mlx(h: dict, samples: np.ndarray) -> str:
    global _hearer
    if _hearer is None:
        _hearer = _Hearer(h)
    return _hearer.hear(samples)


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


def _to_16k(pcm: bytes, rate: int) -> np.ndarray:
    """PCM16 mono at `rate` to float32 at 16 kHz (the resample of local_speech.py lines 349-354)."""
    wave = np.frombuffer(pcm[: len(pcm) // 2 * 2], np.int16).astype(np.float32) / 32768
    if rate != RATE and len(wave):
        at = np.arange(int(len(wave) * RATE / rate)) * rate / RATE
        wave = np.interp(at, np.arange(len(wave)), wave).astype(np.float32)
    return wave


def _label(index: int, h: dict) -> str:
    return f"row {index + 1} ({h['runner']}: {h['model']})"


class HearingTranscription:
    """The speech-to-text object stt.py makes for the spec `local`: the row's hearing list, one utterance at a time."""

    def __init__(self, routes_path: str):
        self.rows = entries(routes_path)
        self.h = self.rows[0]
        self.name = f"{self.h['runner']}:{self.h['model']}"
        self.last_ms = 0.0
        self.answered_by: str | None = None
        self._why: list[str | None] = [problem(h) for h in self.rows]
        self._servers: dict[int, object] = {}

    def _server(self, index: int):
        from .neural_engine import Server

        if index not in self._servers:
            h = self.rows[index]
            self._servers[index] = Server(h["url"], h["serve"])
        return self._servers[index]

    async def _hear_in_order(self, samples: np.ndarray) -> str:
        """Try each row in order; the first that answers gives the words and logs which row answered."""
        loop = asyncio.get_running_loop()
        reasons = []
        for index, h in enumerate(self.rows):
            if self._why[index]:
                reasons.append(f"{_label(index, h)}: {self._why[index]}")
                continue
            try:
                if h["runner"] == "neural-engine":
                    await self._server(index).ensure()
                    run = _neural_engine
                else:
                    run = _parakeet_mlx
                t0 = time.perf_counter()
                text = await loop.run_in_executor(WORKER, run, h, samples)
            except HearingError as exc:
                reasons.append(f"{_label(index, h)}: {exc}")
                continue
            self.answered_by = _label(index, h)
            self.h = h
            self.name = f"{h['runner']}:{h['model']}"
            self.last_ms = (time.perf_counter() - t0) * 1000
            print(f"hearing: {self.answered_by} answered in {self.last_ms:.1f} ms", file=sys.stderr, flush=True)
            return text
        raise HearingError("no hearing row answered: " + "; ".join(reasons))

    async def warm(self) -> None:
        await self._hear_in_order(np.zeros(RATE // 10, np.float32))

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        wave = _to_16k(pcm, rate)
        if len(wave) < RATE // 10:
            return ""
        return await self._hear_in_order(wave)
