"""Early transcription: start speech-to-text in the pause at the end of a request, before the recording ends.

People stop talking a few hundred milliseconds before they let go of the talk keys (push to talk), and a voice
activity detector waits a further hangover of silence before it closes an utterance. Both waits used to come before any
transcription started. Here, once the speaker has been quiet for `pause_ms`, what was said so far is transcribed at
once. When the recording then ends with nothing but quiet audio after that point, that transcript is the answer, so the
release or hangover no longer adds a whole transcription to the wait. If the speaker talks again, the early transcript
is thrown away and the recording is transcribed in full as before.

Talking again is judged more strictly than speech is found: once the pause has started a run, any sound more than
`after_margin_db` above the noise floor, or above `after_min_db`, drops it. A quiet last word is still part of the
request, so only quiet as low as the room keeps the early transcript. The pause itself is timed on that same quiet.

This module names no speech service and no level meter. The caller gives `stt`, any object with an async
`transcribe(pcm, rate)`, and `db_of`, a function from PCM16 bytes to dBFS, and `after_min_db`, the level above which a
sound counts as talking again. The caller keeps the cleaning, stop-word and safety handling of the transcript.
"""

from __future__ import annotations

import asyncio
import time
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

WINDOW_MS = 30


@dataclass
class EarlyStats:
    started: int = 0  # early transcriptions begun
    used: int = 0  # ... whose transcript became the answer
    discarded: int = 0  # ... dropped because the speaker went on
    wait_ms: float = 0.0  # last use: how long the end of the recording still waited for the early transcript
    turn_triggers: int = 0  # early runs triggered by the pluggable turn detector before pause_ms
    early_commits: int = 0  # streaming predictive transcripts committed above confidence threshold


class EarlyTranscriber:
    """Watches one recording as it arrives and transcribes it early.

    feed(chunk, audio) after appending `chunk` to `audio` (the whole recording so far, or a function returning it);
    take() when the recording ends: the transcript, or None when the caller should transcribe the whole recording itself.
    """

    def __init__(
        self,
        stt,
        rate: int,
        *,
        db_of: Callable[[bytes], float],
        after_min_db: float,
        pause_ms: int = 250,
        on_text: Callable[[str], None] | None = None,  # the early transcript, when it is ready
        margin_db: float = 12.0,  # above the noise floor counts as voice
        min_db: float = -45.0,  # absolute floor for voice
        after_margin_db: float = 6.0,  # quiet is at most this far above the floor ...
        noise_db: float = -60.0,
        turn_detector: Any = None,  # optional SmartTurnScorer / Turn for semantic end-of-turn triggering
        stream_stt: Any = None,  # optional EarlybirdStream for predictive 80 ms streaming commits
        require_turn_finished: bool = False,  # when True and turn_detector is set, wait for turn_detector approval
    ):
        self.stt = stt
        self.rate = rate
        self.db_of = db_of
        self.after_min_db = after_min_db
        self.pause_ms = pause_ms
        self.on_text = on_text
        self.margin_db = margin_db
        self.min_db = min_db
        self.after_margin_db = after_margin_db
        self.noise_db = noise_db
        self.turn_detector = turn_detector
        self.stream_stt = stream_stt
        self.require_turn_finished = require_turn_finished
        self.stats = EarlyStats()
        self._heard = False
        self._silent = 0  # samples of quiet since the last voiced window
        self._snap_len: int | None = None  # bytes of the recording the running transcription covers
        self._valid = False  # only quiet audio arrived after the snapshot
        self._task: asyncio.Task | None = None
        self._rest = b""  # an incomplete window carried to the next chunk
        self._asked_quiet_ms: set[int] = set()
        self._stream_text: str | None = None
        self._stream_valid = False
        self._stream_reported_text: str | None = None
        self._turn_finished_for_pause = False

    def _ask_turn_detector(self, pcm: bytes) -> bool:
        det = self.turn_detector
        if det is None:
            return False
        if hasattr(det, "finished_pcm16"):
            return bool(det.finished_pcm16(pcm, self.rate))
        if hasattr(det, "finished"):
            return bool(det.finished(pcm, self.rate))
        if hasattr(det, "finished_samples"):
            try:
                import smart_turn as _st
            except ImportError:  # pragma: no cover - package import fallback
                from . import smart_turn as _st

            samples = _st._pcm16_to_float32(pcm)
            target_rate = int(getattr(det, "rate", self.rate))
            if target_rate != self.rate:
                samples = _st._resample_linear(samples, self.rate, target_rate)
            return bool(det.finished_samples(samples))
        return False

    def _emit_stream_commit(self) -> bool:
        if not (self._stream_valid and self._stream_text):
            return False
        if self._stream_text != self._stream_reported_text:
            self._stream_reported_text = self._stream_text
            self.stats.early_commits += 1
            if self.on_text is not None:
                self.on_text(self._stream_text)
        return True

    @property
    def _window_bytes(self) -> int:
        return max(2, int(self.rate * WINDOW_MS / 1000) * 2)

    def _level(self, window: bytes) -> str:
        """ "voice", "sound" (under the voice threshold, above the room) or "quiet"."""
        db = self.db_of(window)
        if db > max(self.min_db, self.noise_db + self.margin_db):
            return "voice"
        sound = db > max(self.after_min_db, self.noise_db + self.after_margin_db)
        # Before any voice the floor follows the room freely (a fan that was already on); after it, only quiet moves
        # it, so a soft last word cannot lift the floor over itself.
        if not self._heard or not sound:
            self.noise_db = 0.95 * self.noise_db + 0.05 * db
        return "sound" if sound else "quiet"

    def feed(self, chunk: bytes, audio: bytes | bytearray | Callable[[], bytes]) -> None:
        """`audio` is the recording so far, or a function returning it: it is copied only when an early run starts."""
        if self.stream_stt is not None and chunk:
            updates = self.stream_stt.feed_pcm16(chunk, self.rate)
            for upd in updates:
                if getattr(upd, "committed", False) and getattr(upd, "committed_text", None):
                    self._stream_text = upd.committed_text
                    self._stream_valid = True
                    if self._turn_finished_for_pause:
                        self._emit_stream_commit()
                elif getattr(upd, "text", "").strip() and upd.text.strip() != self._stream_text:
                    self._stream_valid = False

        data = self._rest + chunk
        step = self._window_bytes
        whole = len(data) - len(data) % step
        self._rest = data[whole:]
        for i in range(0, whole, step):
            level = self._level(data[i : i + step])
            if level == "quiet" or (level == "sound" and not self._heard):
                self._silent += step // 2
                continue
            if level == "voice":
                self._heard = True
            self._silent = 0
            self._asked_quiet_ms.clear()
            self._turn_finished_for_pause = False
            if self._snap_len is not None and self._valid:
                # They went on talking, maybe softly: the early transcript is incomplete.
                self._valid = False
                self.stats.discarded += 1
            if self._stream_valid and self._stream_reported_text is not None:
                self._stream_valid = False
                self.stats.discarded += 1

        if not self._heard or self._valid or (self._task is not None and not self._task.done()):
            return

        quiet_ms = self._silent * 1000.0 / self.rate
        triggered = False
        pcm_cache: bytes | None = None

        if self.turn_detector is not None and not self._turn_finished_for_pause:
            ask_points = tuple(getattr(self.turn_detector, "ask_after_ms", ()))
            for point_ms in ask_points:
                if quiet_ms >= point_ms and point_ms not in self._asked_quiet_ms:
                    self._asked_quiet_ms.add(point_ms)
                    if pcm_cache is None:
                        pcm_cache = audio() if callable(audio) else bytes(audio)
                    if self._ask_turn_detector(pcm_cache):
                        self._turn_finished_for_pause = True
                        self.stats.turn_triggers += 1
                        triggered = True
                        break

        if not triggered and not self.require_turn_finished and self._silent * 1000 >= self.pause_ms * self.rate:
            triggered = True

        if triggered:
            if self._emit_stream_commit():
                self._valid = True
                self._snap_len = len(pcm_cache) if pcm_cache is not None else len(audio() if callable(audio) else audio)
                return
            self._start(pcm_cache if pcm_cache is not None else (audio() if callable(audio) else bytes(audio)))

    def _start(self, pcm: bytes) -> None:
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return  # no event loop: the caller transcribes at the end as before
        self._snap_len = len(pcm)
        self._valid = True
        self.stats.started += 1
        self._task = loop.create_task(self.stt.transcribe(pcm, self.rate))
        task = self._task

        def ready(done: asyncio.Task) -> None:
            # Only the run that still stands for this recording is reported: a run the voice went on past is cancelled
            # or no longer valid, and its text is never the words of the line.
            if done.cancelled() or done.exception() is not None or self._task is not task or not self._valid:
                return
            if self.on_text is not None:
                self.on_text(done.result())

        task.add_done_callback(ready)

    async def take(self) -> str | None:
        """The early transcript when it covers everything that was said, else None.

        None also when the early run failed: the caller then transcribes the whole recording, which reports any error
        the usual way."""
        task, valid = self._task, self._valid
        stream_text, stream_valid = self._stream_text, self._stream_valid
        heard = self._heard
        self._task, self._valid, self._snap_len = None, False, None
        self._stream_text, self._stream_valid, self._stream_reported_text = None, False, None
        self._asked_quiet_ms.clear()
        self._turn_finished_for_pause = False

        if self.stream_stt is not None and heard:
            t0 = time.perf_counter()
            chosen: str | None = None
            if hasattr(self.stream_stt, "finish"):
                final_upd = self.stream_stt.finish()
                if getattr(final_upd, "committed", False) and getattr(final_upd, "committed_text", None):
                    chosen = final_upd.committed_text
            if chosen is None and stream_valid and stream_text:
                chosen = stream_text
            if chosen and chosen.strip():
                if task is not None:
                    task.cancel()
                    await asyncio.gather(task, return_exceptions=True)
                self.stats.used += 1
                if self.stats.early_commits == 0:
                    self.stats.early_commits += 1
                self.stats.wait_ms = (time.perf_counter() - t0) * 1000
                return chosen.strip()

        if task is None:
            return None
        if not valid:
            # Superseded. A local model cannot be interrupted mid-run (it holds one lock), so the full transcription
            # simply queues behind it.
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)
            return None
        t0 = time.perf_counter()
        try:
            text = await task
        except asyncio.CancelledError:
            raise
        except Exception:
            return None
        if not (text or "").strip():
            return None
        self.stats.used += 1
        self.stats.wait_ms = (time.perf_counter() - t0) * 1000
        return text

    def cancel(self) -> None:
        """Drop any early run (the recording was discarded)."""
        task = self._task
        if task is not None:
            if task.done():
                if not task.cancelled():
                    task.exception()  # retrieved: no "never retrieved" warning for a failed run
            else:
                task.cancel()
        self._task, self._valid, self._snap_len = None, False, None
        self._stream_text, self._stream_valid, self._stream_reported_text = None, False, None
        self._asked_quiet_ms.clear()
        self._turn_finished_for_pause = False
        if self.stream_stt is not None and hasattr(self.stream_stt, "reset"):
            self.stream_stt.reset()
