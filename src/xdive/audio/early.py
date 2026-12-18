"""Early transcription for xdive: the state machine and Earlybird-29M stream adapter are the
canonical tool's; the choice and the level meter are here.

The tool (turn_tools.EarlyTranscriber + EarlybirdStream) starts speech-to-text in the pause at
the end of a request (or streams 80 ms predictive chunks via Earlybird-29M) and keeps the early
transcript only when nothing but quiet follows. This module keeps the `stt_early` setting
("auto" default, "on", "off") and binds xdive's level meter (vad.rms_dbfs) and silence level
(utterance.SILENCE_DBFS, plus the 3 dB the talking-again check has always used).

`stt_early` in the config: "auto" (default) only for speech-to-text that stays on this computer
(an on-device model or the loopback Whisper server), where a discarded early run costs nothing
but CPU; "on" for any vendor (a cloud service may then be called twice for one request); "off" never.
"""

from __future__ import annotations

import inspect
import os
from collections.abc import Callable
from pathlib import Path
from typing import Any

from .stt import voice_stays_local
from .turn_tools import (  # noqa: F401
    EarlyStats,
    EarlybirdModelMissing,
    EarlybirdStats,
    EarlybirdStream,
    EarlybirdUpdate,
)
from .turn_tools import EarlyTranscriber as _EarlyTranscriber
from .utterance import SILENCE_DBFS
from .vad import rms_dbfs

MODES = ("auto", "on", "off")
_EARLY_PARAMS = frozenset(inspect.signature(_EarlyTranscriber.__init__).parameters)


def check_mode(value) -> str:
    """The stt_early setting, normalized; ValueError with the choices when it is not one."""
    mode = str(value or "auto").strip().lower()
    if mode not in MODES:
        raise ValueError(f"stt_early must be one of {', '.join(MODES)} (got {value!r})")
    return mode


def early_enabled(config) -> bool:
    """Whether `config` asks for early transcription with its speech-to-text."""
    mode = check_mode(getattr(config, "stt_early", "auto"))
    if mode == "off":
        return False
    if mode == "on":
        return True
    try:
        return voice_stays_local(config)
    except Exception:
        return False


def earlybird_enabled(config=None) -> bool:
    """Whether predictive Earlybird-29M streaming is opted in via config or environment."""
    if config is not None and bool(getattr(config, "earlybird", False)):
        return True
    env = (os.environ.get("XDIVE_EARLYBIRD") or os.environ.get("FREEFALL_EARLYBIRD") or "").strip().lower()
    return env in ("1", "true", "on", "auto")


def create_earlybird_stream(
    *,
    entry: dict[str, Any] | None = None,
    model_dir: str | Path | None = None,
    config_path: str | Path | None = None,
    allow_fallback: bool = True,
    on_update: Callable[[Any], None] | None = None,
    on_commit: Callable[[Any], None] | None = None,
    fallback_transcriber: Callable[..., Any] | None = None,
) -> Any:
    """Create a canonical EarlybirdStream (MIT, 80 ms predictive chunks) from tool-registry DATA."""
    if EarlybirdStream is None:
        if allow_fallback:
            return None
        raise FileNotFoundError("canonical earlybird_stream module is unavailable in tools or FREEFALL_TOOL_REGISTRY")
    return EarlybirdStream(
        entry=entry,
        model_dir=model_dir,
        config_path=config_path,
        allow_fallback=allow_fallback,
        on_update=on_update,
        on_commit=on_commit,
        fallback_transcriber=fallback_transcriber,
    )


class EarlyTranscriber(_EarlyTranscriber):
    """The canonical tool's transcriber with xdive's level meter and silence level."""

    def __init__(self, stt, rate: int, **kwargs):
        kwargs.setdefault("db_of", rms_dbfs)
        kwargs.setdefault("after_min_db", SILENCE_DBFS + 3.0)
        # Drop optional v3 kwargs cleanly when running against a bare checkout without registry tools.
        for opt in ("turn_detector", "stream_stt", "require_turn_finished"):
            if opt in kwargs and opt not in _EARLY_PARAMS:
                kwargs.pop(opt)
        super().__init__(stt, rate, **kwargs)
