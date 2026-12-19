"""Speech to text from the answer route row's hearing list, through the copied tool tools/audio-transcription.

The hearing list is the `hearing` list of the `answer-a-persons-message` row in the answer routes file (config
`answer_routes`; the copied row is tool-registry tools/route-model-calls/src/model-routes.json). turn.py reads the same
row. This file names no model. The runners, the Neural Engine server keeper and the ordered rows are the tool's
(tools/audio-transcription/do-work/hearing_rows.py); this file reads the row, gives the tool the binary root, and runs
the tool's hearing on the one hearing worker thread.
"""

from __future__ import annotations

import asyncio
import json
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

from . import _runtime

tools_root = _runtime.tools_root

ROW = "answer-a-persons-message"
RATE = 16_000
# The tool's MLX arrays belong to one thread and the GPU takes one job at a time (serve.py lines 34-36).
WORKER = ThreadPoolExecutor(max_workers=1, thread_name_prefix="hearing")


class HearingError(RuntimeError):
    """The hearing model cannot run. The message is for the user."""


def _tool():
    """The tool's rows module, imported from this checkout's (or the app's) copied tools folder."""
    do_work = tools_root() / "audio-transcription" / "do-work"
    if str(do_work) not in sys.path:
        sys.path.insert(0, str(do_work))
    import hearing_rows

    return hearing_rows


def entries(routes_path: str) -> list[dict]:
    """The `hearing` list of the answer row in the routes file at `routes_path`, in the row's order."""
    try:
        row = json.loads(Path(routes_path).expanduser().read_text(encoding="utf-8")).get(ROW)
    except (OSError, ValueError, AttributeError) as exc:
        raise HearingError(f"the answer routes file cannot be read: {type(exc).__name__}") from exc
    hs = row.get("hearing") if isinstance(row, dict) else None
    if not isinstance(hs, list) or not hs:
        raise HearingError(f"{ROW} in {routes_path} has no hearing list")
    return hs


def _to_16k(pcm: bytes, rate: int) -> np.ndarray:
    """PCM16 mono at `rate` to float32 at 16 kHz."""
    wave = np.frombuffer(pcm[: len(pcm) // 2 * 2], np.int16).astype(np.float32) / 32768
    if rate != RATE and len(wave):
        at = np.arange(int(len(wave) * RATE / rate)) * rate / RATE
        wave = np.interp(at, np.arange(len(wave)), wave).astype(np.float32)
    return wave


class HearingTranscription:
    """The speech-to-text object stt.py makes for the spec `local`: the row's hearing list, one utterance at a time."""

    def __init__(self, routes_path: str):
        tool = _tool()
        try:
            self.rows = tool.Rows(entries(routes_path), tools_root())
        except tool.RowError as exc:
            raise HearingError(str(exc)) from exc
        self.last_ms = 0.0
        self.answered_by: str | None = None
        self.name = self._name(0)

    def _name(self, index: int) -> str:
        h = self.rows.rows[index]
        return f"{h['runner']}:{h['model']}"

    async def warm(self) -> None:
        await self.transcribe(np.zeros(RATE, np.float32).tobytes(), RATE)

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        wave = _to_16k(pcm, rate)
        if len(wave) < RATE // 10:
            return ""
        tool = _tool()
        t0 = time.perf_counter()
        try:
            text = await asyncio.get_running_loop().run_in_executor(WORKER, self.rows.hear, wave)
        except tool.RowError as exc:
            raise HearingError(str(exc)) from exc
        index = self.rows.answered_by
        self.answered_by = self.rows.label(index)
        self.name = self._name(index)
        self.last_ms = (time.perf_counter() - t0) * 1000
        print(f"hearing: {self.answered_by} answered in {self.last_ms:.1f} ms", file=sys.stderr, flush=True)
        return text
