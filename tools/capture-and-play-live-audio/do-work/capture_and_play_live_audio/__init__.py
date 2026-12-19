"""Canonical live audio capture, VAD, STT, voice-signature gate, and reply playback.

Submodules load lazily on attribute access or via `load_submodule(name)` so host
applications can invoke `configure(...)` before any submodule binds tools-root
paths, environment variable aliases, or DATA loaders.
"""

from __future__ import annotations

import importlib
from types import ModuleType
from typing import Any

from . import _runtime
from ._runtime import configure

SUBMODULES: tuple[str, ...] = (
    "_runtime",
    "sources",
    "output_device",
    "speech_check",
    "turn_tools",
    "vad",
    "utterance",
    "local_speech",
    "voice_model",
    "voice_tool",
    "speech_speed",
    "hearing_row",
    "silent_words",
    "reply_playback",
    "turn",
    "early",
    "stt",
    "speak",
    "voice",
    "voice_gate",
)

_TOP_EXPORTS: dict[str, tuple[str, str]] = {
    "mic_chunks": ("sources", "mic_chunks"),
    "read_wav": ("sources", "read_wav"),
    "wav_chunks": ("sources", "wav_chunks"),
    "write_wav": ("sources", "write_wav"),
    "FakeSTT": ("stt", "FakeSTT"),
    "make_stt": ("stt", "make_stt"),
    "EnergyVAD": ("vad", "EnergyVAD"),
    "rms_dbfs": ("vad", "rms_dbfs"),
    "VoiceEvent": ("voice", "VoiceEvent"),
    "VoicePipeline": ("voice", "VoicePipeline"),
}


def load_submodule(name: str) -> ModuleType:
    """Import one live-audio submodule by name."""
    if name not in SUBMODULES:
        raise ImportError(f"unknown live-audio submodule: {name!r}")
    return importlib.import_module(f"{__name__}.{name}")


def __getattr__(name: str) -> Any:
    if name in _TOP_EXPORTS:
        mod_name, attr = _TOP_EXPORTS[name]
        mod = load_submodule(mod_name)
        val = getattr(mod, attr)
        globals()[name] = val
        return val
    if name in SUBMODULES:
        mod = load_submodule(name)
        globals()[name] = mod
        return mod
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


__all__ = [
    "SUBMODULES",
    "EnergyVAD",
    "FakeSTT",
    "VoiceEvent",
    "VoicePipeline",
    "_runtime",
    "configure",
    "load_submodule",
    "make_stt",
    "mic_chunks",
    "read_wav",
    "rms_dbfs",
    "wav_chunks",
    "write_wav",
]
