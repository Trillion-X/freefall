"""Early transcription for Freefall: the state machine is the copied tool's, the choice and the level meter are here.

The tool (turn_tools.EarlyTranscriber) starts speech-to-text in the pause at the end of a request and keeps the early
transcript only when nothing but quiet follows. This module keeps the `stt_early` setting ("auto" default, "on", "off")
and binds Freefall's level meter (vad.rms_dbfs) and silence level (utterance.SILENCE_DBFS, plus the 3 dB the talking-
again check has always used).

`stt_early` in the config: "auto" (default) only for speech-to-text that stays on this computer (an on-device model or
the loopback Whisper server), where a discarded early run costs nothing but CPU; "on" for any vendor (a cloud service may
then be called twice for one request); "off" never.
"""

from __future__ import annotations

from .stt import voice_stays_local
from .turn_tools import EarlyTranscriber as _EarlyTranscriber
from .utterance import SILENCE_DBFS
from .vad import rms_dbfs

MODES = ("auto", "on", "off")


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


class EarlyTranscriber(_EarlyTranscriber):
    """The tool's transcriber with Freefall's level meter and silence level."""

    def __init__(self, stt, rate: int, **kwargs):
        kwargs.setdefault("db_of", rms_dbfs)
        kwargs.setdefault("after_min_db", SILENCE_DBFS + 3.0)
        super().__init__(stt, rate, **kwargs)
