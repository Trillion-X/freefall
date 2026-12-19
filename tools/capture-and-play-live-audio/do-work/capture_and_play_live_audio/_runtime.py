"""Host runtime hooks for canonical live audio capture, VAD, STT, voice-gate, and playback.

Provides standalone, brand-free defaults so every module in
`tools/capture-and-play-live-audio/do-work/capture_and_play_live_audio/` works
out of the box without any host application dependency. A host application may
call `configure(...)` once on startup to bind its own tools root, DATA files,
HTTP client, vendor registry, clock, decider types, or environment variable
aliases.
"""

from __future__ import annotations

import json
import os
import statistics
import time
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

import httpx

_TOOL_DIR = Path(__file__).resolve().parents[2]
_READ_DATA = _TOOL_DIR / "read-data"


def _default_tools_root() -> Path:
    return _TOOL_DIR.parent


def _default_hearing_data() -> dict[str, Any]:
    return json.loads((_READ_DATA / "hearing.json").read_text(encoding="utf-8"))


def _default_voice_model_data() -> dict[str, Any]:
    return json.loads((_READ_DATA / "voice-model.json").read_text(encoding="utf-8"))


def _default_own_voice_data() -> dict[str, Any]:
    return json.loads((_READ_DATA / "own-voice.json").read_text(encoding="utf-8"))


def _default_split_spec(spec: str) -> tuple[str, str]:
    s = (spec or "").strip()
    if ":" not in s:
        return s.lower(), ""
    vendor, model = s.split(":", 1)
    return vendor.strip().lower(), model.strip()


class _DefaultVendors:
    _LABELS = {
        "openai": "OpenAI",
        "gemini": "Google Gemini",
        "groq": "Groq",
        "deepseek": "DeepSeek",
        "whisper-local": "Whisper Local",
        "hearing": "Hearing Route",
    }

    def label(self, vendor: str) -> str:
        return self._LABELS.get(vendor, vendor)

    def keyless(self, vendor: str) -> bool:
        return vendor in ("whisper-local", "hearing", "local")


class _DefaultConfig:
    stt: str = "hearing"
    stt_language: str = ""
    answer_routes: str = ""

    def api_key(self, vendor: str) -> str:
        return os.environ.get(f"{vendor.upper().replace('-', '_')}_API_KEY", "")

    def base_url(self, vendor: str) -> str:
        return ""

    def base_url_unchecked(self, vendor: str) -> str:
        return "http://127.0.0.1:8178/v1" if vendor == "whisper-local" else ""


@dataclass
class _DefaultQuestion:
    name: str
    kind: str = "predicate"
    instructions: str = ""
    choices: tuple[str, ...] = ()
    schema: dict[str, Any] | None = None


class _DefaultDecider(Protocol):
    async def decide(
        self,
        questions: Sequence[Any],
        *,
        text: str | None = None,
        images: Sequence[Any] = (),
    ) -> dict[str, Any]: ...


class _DefaultDecideModule:
    Question = _DefaultQuestion
    Decider = _DefaultDecider

    @staticmethod
    def addressed_to_agent() -> _DefaultQuestion:
        return _DefaultQuestion(
            name="addressed_to_agent",
            kind="predicate",
            instructions="Is this utterance addressed to the voice assistant?",
        )


@dataclass
class _DefaultLineClock:
    marks: dict[str, float] = field(default_factory=dict)

    def mark(self, name: str, at: float | None = None) -> None:
        self.marks.setdefault(name, time.monotonic() if at is None else at)


class _DefaultClockOffset:
    def __init__(self) -> None:
        self._samples: deque[float] = deque(maxlen=32)

    def add(self, value: float) -> None:
        self._samples.append(value)

    def value(self) -> float | None:
        return statistics.median(self._samples) if self._samples else None


def _default_keep_row(timing_dir: Path | None, clock: Any, offset: Any = None) -> None:
    return None


def _default_http_client(base_url: str = "") -> httpx.AsyncClient:
    return httpx.AsyncClient(timeout=httpx.Timeout(connect=10.0, read=60.0, write=30.0, pool=10.0))


def _default_safe_error_text(body: bytes, limit: int = 200) -> str:
    return " ".join(body.decode("utf-8", errors="replace").split())[:limit]


_STATE: dict[str, Any] = {
    "tools_root": _default_tools_root,
    "hearing_data": _default_hearing_data,
    "voice_model_data": _default_voice_model_data,
    "own_voice_data": _default_own_voice_data,
    "registry_env_vars": ("TOOL_REGISTRY_DIR",),
    "models_dir_envs": ("LIVE_AUDIO_MODELS_DIR",),
    "models_dir_app_name": "live-audio",
    "models_dir_dot_name": ".live-audio",
    "speech_language_envs": ("LIVE_AUDIO_SPEECH_LANGUAGE",),
    "earlybird_envs": ("LIVE_AUDIO_EARLYBIRD",),
    "people_prints_envs": ("LIVE_AUDIO_PEOPLE_PRINTS",),
    "log_prefix": "[live-audio]",
    "cli_name": "live-audio",
    "voice_extra_hint": "pip install sounddevice",
    "no_runtime_py_message": (
        "On-device speech needs Python 3.12 or 3.13; running on "
        "{major}.{minor} here. Install Python 3.13 and rebuild the environment."
    ),
    "no_runtime_extra_message": (
        "On-device speech is not installed (missing local-stt dependencies: onnx-asr, onnxruntime, numpy)."
    ),
    "extra_polite_words": (),
    "vendors": _DefaultVendors(),
    "config_cls": _DefaultConfig,
    "split_spec": _default_split_spec,
    "http_client": _default_http_client,
    "safe_error_text": _default_safe_error_text,
    "clock_offset_cls": _DefaultClockOffset,
    "line_clock_cls": _DefaultLineClock,
    "keep_row": _default_keep_row,
    "decide_base": _DefaultDecideModule,
}


def configure(**kwargs: Any) -> None:
    """Override host-specific hooks or brand metadata."""
    for key, value in kwargs.items():
        if key not in _STATE:
            raise KeyError(f"unknown live-audio runtime hook: {key!r}")
        _STATE[key] = value


def get(key: str) -> Any:
    return _STATE[key]


def tools_root() -> Path:
    fn: Callable[[], Path] = _STATE["tools_root"]
    return Path(fn())


def registry_tools_dir() -> Path:
    for name in _STATE["registry_env_vars"]:
        val = os.environ.get(name)
        if val:
            return Path(val) / "tools"
    return Path.home() / "dev" / "tool-registry" / "tools"


def env_first(keys_hook: str) -> str | None:
    for name in _STATE[keys_hook]:
        val = os.environ.get(name)
        if val is not None and val != "":
            return val
    return None


def hearing_data() -> dict[str, Any]:
    fn: Callable[[], dict[str, Any]] = _STATE["hearing_data"]
    return fn()


def voice_model_data() -> dict[str, Any]:
    fn: Callable[[], dict[str, Any]] = _STATE["voice_model_data"]
    return fn()


def own_voice_data() -> dict[str, Any]:
    fn: Callable[[], dict[str, Any]] = _STATE["own_voice_data"]
    return fn()


def split_spec(spec: str) -> tuple[str, str]:
    fn: Callable[[str], tuple[str, str]] = _STATE["split_spec"]
    return fn(spec)


def http_client(base_url: str = "") -> httpx.AsyncClient:
    fn: Callable[[str], httpx.AsyncClient] = _STATE["http_client"]
    return fn(base_url)


def safe_error_text(body: bytes, limit: int = 200) -> str:
    fn: Callable[[bytes, int], str] = _STATE["safe_error_text"]
    return fn(body, limit)


def keep_row(timing_dir: Path | None, clock: Any, offset: Any = None) -> None:
    fn: Callable[..., None] = _STATE["keep_row"]
    fn(timing_dir, clock, offset)
