"""Standalone unit tests for canonical tools/capture-and-play-live-audio/."""

from __future__ import annotations

import asyncio
import math
import struct
import sys
from pathlib import Path

TOOL_ROOT = Path(__file__).resolve().parents[1]
DO_WORK = str(TOOL_ROOT / "do-work")
if DO_WORK not in sys.path:
    sys.path.insert(0, DO_WORK)

import capture_and_play_live_audio as live_audio  # noqa: E402


def _sine_pcm(freq_hz: float, duration_s: float, rate: int = 16000, amp: int = 12000) -> bytes:
    n = int(rate * duration_s)
    samples = [int(amp * math.sin(2.0 * math.pi * freq_hz * i / rate)) for i in range(n)]
    return struct.pack(f"<{n}h", *samples)


def test_all_submodules_import_cleanly():
    for name in live_audio.SUBMODULES:
        mod = live_audio.load_submodule(name)
        assert mod is not None


def test_wav_roundtrip_and_resampling(tmp_path: Path):
    sources = live_audio.load_submodule("sources")
    pcm = _sine_pcm(440.0, 0.25, rate=24000)
    wav = tmp_path / "tone.wav"
    sources.write_wav(wav, pcm, 24000)
    read_pcm, rate = sources.read_wav(wav)
    assert rate == 24000
    assert read_pcm == pcm

    down = sources.resample(pcm, 24000, 16000)
    assert abs(len(down) - int(len(pcm) * 16000 / 24000)) <= 4


def test_vad_and_utterance_utilities():
    vad = live_audio.load_submodule("vad")
    utterance = live_audio.load_submodule("utterance")

    silence = b"\x00\x00" * 1600
    speech = _sine_pcm(300.0, 0.2, rate=16000, amp=15000)

    assert not utterance.heard_speech(silence, 16000)
    assert utterance.heard_speech(speech, 16000)
    assert vad.rms_dbfs(speech) > vad.rms_dbfs(silence)

    assert utterance.clean_transcript("[BLANK_AUDIO] hello (coughs) world") == "hello world"
    assert utterance.clean_transcript("[BLANK_AUDIO]") == ""
    assert utterance.is_stop("stop")
    assert utterance.is_stop("okay stop now")
    assert not utterance.is_stop("stop the timer")


def test_voice_pipeline_with_fake_stt():
    async def _run():
        stt = live_audio.load_submodule("stt")
        voice = live_audio.load_submodule("voice")

        events = []

        async def chunks():
            speech = _sine_pcm(350.0, 0.03, rate=16000, amp=16000)
            silence = b"\x00\x00" * 480
            for _ in range(5):
                yield silence, 16000
            for _ in range(30):
                yield speech, 16000
            for _ in range(45):
                yield silence, 16000

        pipe = voice.VoicePipeline(
            stt=stt.FakeSTT("open notes"),
            decider=None,
            on_final=lambda text: events.append(text),
        )
        await pipe.run(chunks())
        return events

    events = asyncio.run(_run())
    assert events == ["open notes"]


def test_voice_model_pin_and_local_speech_catalog():
    voice_model = live_audio.load_submodule("voice_model")
    local_speech = live_audio.load_submodule("local_speech")

    m = voice_model.model()
    ((fname, (remote, size, sha)),) = m.files.items()
    assert fname == remote == "voxceleb_resnet34_LM.onnx"
    assert len(m.revision) == 40
    assert len(sha) == 64
    assert size == 26530309
    assert local_speech.is_local("parakeet:v3")
    assert not local_speech.is_local("openai:whisper-1")


def test_speak_own_voice_rows_and_voice_gate_precondition():
    import numpy as np

    speak = live_audio.load_submodule("speak")
    vg = live_audio.load_submodule("voice_gate")

    rows = speak._own_voice_rows()
    assert rows["owner"] == "tool:tell-our-own-voice-from-what-was-heard"
    assert "input" in rows

    t = np.arange(16000, dtype=np.float32) / 16000.0
    sig = 0.05 * np.sin(2.0 * np.pi * 300.0 * t) + 0.1
    cond = vg.precondition_audio(sig, sample_rate=16000)
    assert abs(float(np.mean(cond))) < 0.02
    rms, snr_db, spectral_snr_db = vg.measure_speech_snr(cond, sample_rate=16000)
    assert rms > 0.01 and snr_db >= 0.0 and spectral_snr_db >= 0.0
