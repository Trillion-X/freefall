"""Only the enrolled person's own voice reaches an AI (Freefall glue).

The check is the copied know-who-is-in-this tool's judge_me (tools/know-who-is-in-this, copied from the tool registry): a
finished line's voice against the voice prints, the person being the print marked me. This module loads the copied tool,
measures the line with its measure.embed and asks judge_me. Prints stay on this device: read here, never sent.

When the voice model cannot load (pyannote and torch are not in the brain's locked environment), the gate is off: the line
goes on as it did before, and the reason is logged once.
"""

from __future__ import annotations

import asyncio
import importlib.util
import json
import os
import time
from pathlib import Path

from ..audio.sources import resample
from . import voice_model
from .. import tools_root

RATE = 16000  # the voice model's sample rate
BRAIN_RATE = 24000  # the rate of the line the brain holds (session.listen's pcm)
TOOL = tools_root.root() / "know-who-is-in-this"  # a path only: nothing is read until the gate is used
PRINTS = Path(os.environ.get("FREEFALL_PEOPLE_PRINTS") or Path.home() / ".local" / "share" / "people-prints" / "voice-print.json")


def _load(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


def lets_through(kind: str, stop_or_pause: bool, source: str = "live") -> bool:
    """Only the person's own voice goes on in ambient/always-on listening.
    Explicit push-to-talk (source == 'push_to_talk') bypasses speaker-rejection ('other'/'unsure')
    and short-duration ('short') drops because the user intentionally held the Talk key.
    In ambient mode, a line too short to judge goes on only when it is a stop or pause phrase
    (the hearing.json rows stop_phrases and mic.pause_phrases, read by the caller), so "stop" is never lost to length."""
    if source == "push_to_talk":
        return True
    return kind == "me" or (kind == "short" and stop_or_pause)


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
                if not voice_model.installed():
                    raise FileNotFoundError(
                        f"the voice model is not downloaded ({voice_model.file()}); run: freefall voice-model install"
                    )
                measure.voice_model(str(voice_model.file()))  # the onnx session, loaded once
                self._ready = (who_is_in, measure, prints)
            except Exception as exc:  # the gate is off until the model loads; the reason is logged once
                self._ready = f"{type(exc).__name__}: {exc}"
        return self._ready if isinstance(self._ready, tuple) else None

    def _measure_sync(self, measure, pcm: bytes):
        import numpy as np

        samples = np.frombuffer(resample(pcm, BRAIN_RATE, RATE), dtype="<i2").astype(np.float32) / 32768.0
        vector = measure.embed(samples, str(voice_model.file()))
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
        """Waits for a started measurement, asks the tool's judge_me, and logs the verdict with its ms."""
        vector, ms = await task
        who_is_in, _measure, prints = self._ready
        kind = who_is_in.judge_me(vector, prints)
        self._log(f"voice gate: {kind} in {ms:.0f} ms")
        return kind
