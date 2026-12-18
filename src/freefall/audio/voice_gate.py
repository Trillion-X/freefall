"""Only the enrolled person's own voice reaches an AI.

A finished line is measured by the copied know-who-is-in-this tool (tools/know-who-is-in-this/do-work/measure.py: the
wespeaker voice print, 256 numbers) and judged by its read-data/who_is_in.py against the people's voice prints. The person
is the print whose `me` flag is true, never a name. Every threshold is the tool's own VOICE_RULES (data, not literals here).
Prints stay on this device: this module only reads them and never sends them anywhere.

When the voice model cannot load (pyannote and torch are not in the brain's locked environment), the gate is off: the line
goes on as it did before, and the reason is logged once. Nothing is judged without the model.
"""

from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import time
from pathlib import Path

from ..audio.sources import resample

RATE = 16000  # the voice model's sample rate
BRAIN_RATE = 24000  # the rate of the line the brain holds (session.listen's pcm)
REPO = Path(__file__).resolve().parents[3]
TOOL = REPO / "tools" / "know-who-is-in-this"
PRINTS = Path(os.environ.get("FREEFALL_PEOPLE_PRINTS") or Path.home() / ".local" / "share" / "people-prints" / "voice-print.json")


def _load(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


def verdict_of(who_is_in, vector, prints) -> str:
    """'me' when the line's voice is the enrolled `me` print, 'unsure' when it could be more than one person, else 'other'.
    Only 'me' reaches an AI. `vector` None (too short to measure) is 'short'."""
    if vector is None:
        return "short"
    who, _score, _unsure = who_is_in.best_of(vector, prints, who_is_in.VOICE_RULES)
    if who is not None:
        return "me" if who["me"] else "other"
    if _unsure:
        return "unsure"
    return "other"


class VoiceGate:
    def __init__(self, log):
        self._log = log
        self._ready = None  # (who_is_in, measure, prints) once the model loaded; a str reason when it did not
        self._reason_logged = False

    def _load_model(self):
        if self._ready is None:
            try:
                who_is_in = _load(TOOL / "read-data" / "who_is_in.py", "freefall_who_is_in")
                measure = _load(TOOL / "do-work" / "measure.py", "freefall_voice_measure")
                prints = list(json.loads(PRINTS.read_text(encoding="utf-8")).values())
                if sum(1 for p in prints if p.get("me")) != 1:
                    raise ValueError("exactly one voice print must be marked me")
                measure.voice_model()  # loads the model once; ImportError when pyannote is not in this brain
                self._ready = (who_is_in, measure, prints)
            except Exception as exc:  # the gate is off until the model loads; the reason is logged once
                self._ready = f"{type(exc).__name__}: {exc}"
        return self._ready if isinstance(self._ready, tuple) else None

    def _measure_sync(self, measure, pcm: bytes):
        import numpy as np

        samples = np.frombuffer(resample(pcm, BRAIN_RATE, RATE), dtype="<i2").astype(np.float32) / 32768.0
        vector = measure.embed(samples)
        return None if vector is None else vector.tolist()

    def start(self, pcm: bytes):
        """Starts measuring the line's voice beside its transcription. None when the gate is off (logged once)."""
        ready = self._load_model()
        if ready is None:
            if not self._reason_logged:
                self._log(f"voice gate off: the voice model did not load ({self._ready}); lines are not judged by voice")
                self._reason_logged = True
            return None
        _who, measure, _prints = ready
        return asyncio.create_task(self._timed(measure, pcm))

    async def _timed(self, measure, pcm: bytes):
        started = time.perf_counter()
        vector = await asyncio.to_thread(self._measure_sync, measure, pcm)
        return vector, (time.perf_counter() - started) * 1000

    async def judge(self, task) -> str:
        """Waits for a started measurement and says the line's verdict, logging its ms."""
        vector, ms = await task
        who_is_in, _measure, prints = self._ready
        kind = verdict_of(who_is_in, vector, prints)
        self._log(f"voice gate: {kind} in {ms:.0f} ms")
        return kind
