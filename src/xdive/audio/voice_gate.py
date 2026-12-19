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
import io
import json
import os
import tempfile
import time
import wave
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


def _resolve_prints_path(prints_path: Path | None = None) -> Path:
    if prints_path is not None:
        return Path(prints_path)
    return Path(PRINTS)


def read_voice_prints(prints_path: Path | None = None) -> dict[str, dict]:
    """Read the local voice-print.json map ({person_id: record}), or {} when absent/unreadable."""
    path = _resolve_prints_path(prints_path)
    if not path.is_file():
        return {}
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    if not isinstance(raw, dict):
        return {}
    return {str(k): v for k, v in raw.items() if isinstance(v, dict)}


def read_face_prints(prints_path: Path | None = None) -> dict[str, dict]:
    """Read sibling face-print.json in the same people-prints folder, or {} when absent."""
    voice_path = _resolve_prints_path(prints_path)
    face_path = voice_path.parent / "face-print.json"
    if not face_path.is_file():
        return {}
    try:
        raw = json.loads(face_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    if not isinstance(raw, dict):
        return {}
    return {str(k): v for k, v in raw.items() if isinstance(v, dict)}


def default_me_person(prints_path: Path | None = None) -> dict | None:
    """Return the `me: true` person entry from voice-print.json (or None if absent)."""
    prints = read_voice_prints(prints_path)
    for rec in prints.values():
        if rec.get("me") is True:
            return rec
    return None


def decode_audio_to_16k_float32(audio_bytes: bytes, *, sample_rate: int = BRAIN_RATE):
    """Decode WAV (RIFF/WAVE) or raw mono int16 PCM bytes into 16 kHz float32 samples in [-1, 1]."""
    import numpy as np

    if not audio_bytes:
        raise ValueError("audio payload is empty")
    if len(audio_bytes) >= 12 and audio_bytes[:4] == b"RIFF" and audio_bytes[8:12] == b"WAVE":
        try:
            with wave.open(io.BytesIO(audio_bytes), "rb") as wf:
                channels = wf.getnchannels()
                sampwidth = wf.getsampwidth()
                framerate = wf.getframerate()
                frames = wf.readframes(wf.getnframes())
        except wave.Error as exc:
            raise ValueError(f"invalid WAV audio: {exc}") from exc
        if sampwidth != 2:
            raise ValueError(f"WAV audio must be 16-bit PCM (got {sampwidth * 8}-bit)")
        if channels < 1:
            raise ValueError("WAV audio has no channels")
        raw_i16 = np.frombuffer(frames, dtype="<i2")
        if channels > 1:
            usable = (len(raw_i16) // channels) * channels
            mono_i16 = raw_i16[:usable].reshape(-1, channels).mean(axis=1).astype("<i2")
            pcm_mono = mono_i16.tobytes()
        else:
            pcm_mono = raw_i16.tobytes()
        src_rate = framerate
    else:
        usable = len(audio_bytes) - (len(audio_bytes) % 2)
        pcm_mono = audio_bytes[:usable]
        src_rate = int(sample_rate or BRAIN_RATE)

    if src_rate <= 0:
        raise ValueError(f"invalid sample_rate: {src_rate}")
    pcm_16k = resample(pcm_mono, src_rate, RATE) if src_rate != RATE else pcm_mono
    return np.frombuffer(pcm_16k, dtype="<i2").astype(np.float32) / 32768.0


def _write_print_record(target_path: Path, record_value: dict) -> None:
    """Persist one voice print record atomically (0700 folder / 0600 file), preserving other people."""
    if target_path.name == "voice-print.json":
        print_files = _load(TOOL / "read-data" / "print_files.py", "freefall_print_files")
        print_files.keep("voice", record_value, prints_dir=str(target_path.parent))
        return
    target_path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    current = read_voice_prints(target_path)
    current[record_value["person"]] = record_value
    fd, tmp_name = tempfile.mkstemp(dir=str(target_path.parent), prefix=".print-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(current, handle)
        os.chmod(tmp_name, 0o600)
        os.replace(tmp_name, target_path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def enroll_voice_sample(
    name: str,
    audio_bytes: bytes,
    *,
    consent: str | None = None,
    me: bool = True,
    sample_rate: int = BRAIN_RATE,
    prints_path: Path | None = None,
    embed_fn=None,
) -> dict:
    """Compute a 256-dim wespeaker embedding and append it to voice-print.json without losing prior samples.

    Reuses existing `me` consent when `consent` is omitted and the person already has recorded consent;
    otherwise requires an explicit non-empty `consent` string.
    """
    who_is_in = _load(TOOL / "read-data" / "who_is_in.py", "freefall_who_is_in")
    target_path = _resolve_prints_path(prints_path)
    existing_map = read_voice_prints(target_path)

    clean_name = str(name or "").strip()
    if not clean_name:
        existing_me = default_me_person(target_path)
        if existing_me and existing_me.get("name"):
            clean_name = str(existing_me["name"]).strip()
    if not clean_name:
        raise ValueError("person name is required to enrol a voice sample")

    person_slug = who_is_in.slug(clean_name)
    existing = existing_map.get(person_slug)
    if existing is None and me:
        existing_me = default_me_person(target_path)
        if existing_me is not None and who_is_in.slug(existing_me.get("name", "")) == person_slug:
            existing = existing_me

    resolved_consent = str(consent or "").strip()
    if not resolved_consent:
        prior_consents = existing.get("consent") if isinstance(existing, dict) else None
        if isinstance(prior_consents, list) and prior_consents:
            last = prior_consents[-1]
            prior_said = str(last.get("said") or "").strip() if isinstance(last, dict) else ""
            if prior_said:
                resolved_consent = prior_said
        if not resolved_consent and me:
            existing_me = default_me_person(target_path)
            me_consents = existing_me.get("consent") if isinstance(existing_me, dict) else None
            if isinstance(me_consents, list) and me_consents:
                last = me_consents[-1]
                prior_said = str(last.get("said") or "").strip() if isinstance(last, dict) else ""
                if prior_said:
                    resolved_consent = prior_said
    if not resolved_consent:
        raise ValueError("Say who agreed to be known by their voice here, and how, before enrolling them.")

    samples = decode_audio_to_16k_float32(audio_bytes, sample_rate=sample_rate)
    if len(samples) < RATE:
        raise ValueError("Recording is too short to measure a voice print — speak for at least 1 second.")

    if embed_fn is not None:
        raw_vec = embed_fn(samples)
    else:
        measure = _load(TOOL / "do-work" / "measure.py", "freefall_voice_measure")
        if not voice_model.installed():
            raise FileNotFoundError(
                f"the voice model is not downloaded ({voice_model.file()}); run: freefall voice-model install"
            )
        raw_vec = measure.embed(samples, str(voice_model.file()))

    if raw_vec is None:
        raise ValueError("Could not measure a voice print from that recording — speak clearly for 2 seconds.")

    vec_list = raw_vec.tolist() if hasattr(raw_vec, "tolist") else list(raw_vec)
    unit_vec = who_is_in.unit(vec_list, 256)

    prior_samples = list(existing.get("samples") or []) if isinstance(existing, dict) else []
    if prior_samples:
        match_score = round(max(who_is_in.alike(unit_vec, s) for s in prior_samples), 4)
    else:
        match_score = 1.0

    is_me = bool(me or (isinstance(existing, dict) and existing.get("me")))
    record = who_is_in.print_record(
        "voice",
        clean_name,
        [unit_vec],
        resolved_consent,
        existing=existing,
        me=is_me,
    )
    _write_print_record(target_path, record["value"])
    return {
        "ok": True,
        "person": record["value"]["person"],
        "name": record["value"]["name"],
        "me": record["value"]["me"],
        "samples_count": len(record["value"]["samples"]),
        "prior_samples_count": len(prior_samples),
        "match_score": match_score,
        "embedding_dim": len(unit_vec),
    }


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
    def __init__(self, log, *, enabled: bool = True, prints_path: Path | None = None):
        self._log = log
        self.enabled: bool = bool(enabled)
        self._prints_path: Path | None = Path(prints_path) if prints_path is not None else None
        self._ready = None  # (who_is_in, measure, prints) once the model loaded; a str reason when it did not
        self._reason_logged = False

    def set_enabled(self, enabled: bool) -> bool:
        """Toggle speaker-ID lock ('Only my voice') live without restarting the app."""
        new_val = bool(enabled)
        if new_val != self.enabled:
            self.enabled = new_val
            self._log(f"voice gate: {'enabled (Only my voice)' if new_val else 'disabled (all voices allowed)'}")
        return self.enabled

    def reload(self, prints_path: Path | None = None) -> bool:
        """Reload voice-print.json live so newly enrolled mic samples take effect immediately."""
        if prints_path is not None:
            self._prints_path = Path(prints_path)
        target = _resolve_prints_path(self._prints_path)
        self._reason_logged = False
        if isinstance(self._ready, tuple):
            who_is_in, measure, _old_prints = self._ready
            try:
                prints = list(json.loads(target.read_text(encoding="utf-8")).values())
                if sum(1 for p in prints if p.get("me")) != 1:
                    raise ValueError("exactly one voice print must be marked me")
                self._ready = (who_is_in, measure, prints)
                self._log(f"voice gate: reloaded {len(prints)} voice print(s) live")
                return True
            except Exception as exc:
                self._ready = f"{type(exc).__name__}: {exc}"
                return False
        self._ready = None
        return self._load_model() is not None

    def _load_model(self):
        if self._ready is None:
            try:
                who_is_in = _load(TOOL / "read-data" / "who_is_in.py", "freefall_who_is_in")
                measure = _load(TOOL / "do-work" / "measure.py", "freefall_voice_measure")
                target = _resolve_prints_path(self._prints_path)
                prints = list(json.loads(target.read_text(encoding="utf-8")).values())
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
        if not self.enabled:
            return None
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
