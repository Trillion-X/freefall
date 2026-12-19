"""Thin app glue loading canonical live audio modules from tools/capture-and-play-live-audio.

All live audio implementations (WAV/mic I/O, CoreAudio output detection, VAD,
utterance utilities, local/cloud STT, VoicePipeline, VoiceGate, spoken reply
playback, and sibling tool adapters) live in
`tools/capture-and-play-live-audio/do-work/capture_and_play_live_audio/`
(synced from `Trillion-X/tool-registry`).

This shim binds xdive's tools_root, DATA files (`hearing.json`,
`voice-model.json`), HTTP client, clock, vendors, decider types, and env-var
aliases before aliasing every submodule into `xdive.audio.<name>`.
"""

from __future__ import annotations

import json
import sys
from importlib.resources import files

from .. import tools_root as _tools_root
from .. import vendors as _vendors
from ..clock import ClockOffset, LineClock, keep_row
from ..config import Config, split_spec
from ..decide import base as _decide_base
from ..providers import _http as _providers_http

_LIVE_AUDIO_DO_WORK = str(_tools_root.root() / "capture-and-play-live-audio" / "do-work")
if _LIVE_AUDIO_DO_WORK not in sys.path:
    sys.path.insert(0, _LIVE_AUDIO_DO_WORK)

import capture_and_play_live_audio as _audio_pkg  # noqa: E402


def _load_hearing_data() -> dict:
    return json.loads(files("xdive").joinpath("hearing.json").read_text(encoding="utf-8"))


def _load_voice_model_data() -> dict:
    return json.loads(files("xdive").joinpath("voice-model.json").read_text(encoding="utf-8"))


_audio_pkg.configure(
    tools_root=_tools_root.root,
    hearing_data=_load_hearing_data,
    voice_model_data=_load_voice_model_data,
    registry_env_vars=("XDIVE_TOOL_REGISTRY", "TOOL_REGISTRY_DIR"),
    models_dir_envs=("XDIVE_MODELS_DIR", "LIVE_AUDIO_MODELS_DIR"),
    models_dir_app_name="xdive",
    models_dir_dot_name=".xdive",
    speech_language_envs=("XDIVE_SPEECH_LANGUAGE", "LIVE_AUDIO_SPEECH_LANGUAGE"),
    earlybird_envs=("XDIVE_EARLYBIRD", "LIVE_AUDIO_EARLYBIRD"),
    people_prints_envs=("XDIVE_PEOPLE_PRINTS", "LIVE_AUDIO_PEOPLE_PRINTS"),
    log_prefix="[xdive]",
    cli_name="xdive",
    voice_extra_hint="install the voice extra ('xdive[voice]')",
    no_runtime_py_message=(
        "On-device speech needs Python 3.12 or 3.13; xdive runs on "
        "{major}.{minor} here. Install Python 3.13, delete the .venv folder in the xdive folder, then run: make app"
    ),
    no_runtime_extra_message=(
        "On-device speech is not part of this brain (the local-stt extra). xdive.dmg includes it; "
        "for a source install with Python 3.12 or 3.13, run in the xdive folder: make app"
    ),
    extra_polite_words=("xdive",),
    vendors=_vendors,
    config_cls=Config,
    split_spec=split_spec,
    http_client=_providers_http.client,
    safe_error_text=_providers_http._safe_error_text,
    clock_offset_cls=ClockOffset,
    line_clock_cls=LineClock,
    keep_row=keep_row,
    decide_base=_decide_base,
)

_OPTIONAL_SUBMODULES = {"turn"}

for _name in _audio_pkg.SUBMODULES:
    if _name == "_runtime":
        continue
    try:
        _mod = _audio_pkg.load_submodule(_name)
    except ModuleNotFoundError:
        if _name in _OPTIONAL_SUBMODULES:
            continue
        raise
    globals()[_name] = _mod
    sys.modules[f"{__name__}.{_name}"] = _mod

_sources = sys.modules[f"{__name__}.sources"]
_stt = sys.modules[f"{__name__}.stt"]
_stt.vendors = _vendors
_local_speech = sys.modules.get(f"{__name__}.local_speech")
if _local_speech is not None:
    _local_speech.NO_RUNTIME = _audio_pkg._runtime.get("no_runtime_extra_message")
    _local_speech.UNSUPPORTED = _audio_pkg._runtime.get("no_runtime_py_message").format(
        major=sys.version_info[0], minor=sys.version_info[1]
    )
_utterance = sys.modules.get(f"{__name__}.utterance")
if _utterance is not None and hasattr(_utterance, "_BEFORE_NOT_A_COMMAND"):
    _utterance._BEFORE_NOT_A_COMMAND.update({"type", "write", "say"})
_vad = sys.modules[f"{__name__}.vad"]
_voice = sys.modules[f"{__name__}.voice"]

mic_chunks = _sources.mic_chunks
read_wav = _sources.read_wav
wav_chunks = _sources.wav_chunks
write_wav = _sources.write_wav
FakeSTT = _stt.FakeSTT
make_stt = _stt.make_stt
EnergyVAD = _vad.EnergyVAD
rms_dbfs = _vad.rms_dbfs
VoiceEvent = _voice.VoiceEvent
VoicePipeline = _voice.VoicePipeline

__all__ = [
    "EnergyVAD",
    "FakeSTT",
    "VoiceEvent",
    "VoicePipeline",
    "make_stt",
    "mic_chunks",
    "read_wav",
    "rms_dbfs",
    "wav_chunks",
    "write_wav",
]
