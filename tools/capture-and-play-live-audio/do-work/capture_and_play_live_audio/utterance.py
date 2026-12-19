"""What a push-to-talk recording asks for, before anything is planned.

  heard_speech(pcm, rate)   False for silence: nothing is transcribed (or sent
                            to a cloud speech service) for a recording without
                            a single loud enough moment
  clean_transcript(text)    drops the non-speech tags speech-to-text writes for
                            noise ("[BLANK_AUDIO]", "(coughing)", "[gunshot]", "♪")
  is_stop(text)             True when the whole utterance is a stop word
                            ("stop", "arrête", "توقف" ...), or a short line
                            (at most 6 words) ends in one ("Okay, that's stop
                            now"): the session stops the running task instead
                            of starting a new one

"stop the timer" stays a task: the stop word is not at the end.
"""

from __future__ import annotations

import re
import unicodedata

from . import _runtime
from .vad import rms_dbfs

# Quieter than this in every 30 ms window: digital or near silence. Far below
# speech from any microphone (about -40 to -15 dBFS), so a quiet speaker
# still gets through; a noisy room does too and is left to the transcript check.
SILENCE_DBFS = -55.0
_WINDOW_S = 0.03


def heard_speech(pcm: bytes, rate: int) -> bool:
    step = max(2, int(rate * _WINDOW_S) * 2)
    return any(rms_dbfs(pcm[i : i + step]) > SILENCE_DBFS for i in range(0, len(pcm), step))


# [BLANK_AUDIO], [ Silence ], (coughs), (music), *laughs*, ♪ ... ♪
_TAGS = re.compile(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|[♪♫]+")


def clean_transcript(text: str) -> str:
    """The spoken words only; "" when the transcript holds nothing but noise tags."""
    words = _TAGS.sub(" ", text or "")
    if not any(unicodedata.category(ch)[0] in "LN" for ch in words):
        return ""
    return " ".join(words.split())


def _norm(text: str) -> str:
    """Lower case, no punctuation except ' and -, no combining marks (Arabic
    short vowels, decomposed accents), single spaces."""
    s = unicodedata.normalize("NFD", text.replace("’", "'").lower())
    s = "".join(
        " " if unicodedata.category(ch)[0] == "P" and ch not in "'-" else ch
        for ch in s
        if unicodedata.category(ch) != "Mn"
    )
    return " ".join(s.split()).strip(" '-")


def _stop_words() -> set[str]:
    return {_norm(w) for w in _runtime.hearing_data()["stop_phrases"]}

_BASE_POLITE = ("hey", "ok", "okay", "please", "s'il te plait", "por favor", "bitte", "من فضلك")

def _polite_patterns() -> tuple[re.Pattern[str], re.Pattern[str]]:
    extra = tuple(_runtime.get("extra_polite_words") or ())
    polite = "|".join(re.escape(w) for w in (*_BASE_POLITE, *extra))
    return re.compile(rf"^(?:(?:{polite})\s+)+"), re.compile(rf"(?:\s+(?:{polite}))+$")

_STOP_WORDS = _stop_words()
_POLITE = "|".join(_BASE_POLITE)
_LEAD, _TRAIL = _polite_patterns()


# A short line whose last words are a stop phrase is a stop command ("Okay, that's stop now"). Longer lines, questions
# and negated or descriptive uses are not: "how do I stop the leak", "don't stop", "the timer should stop".
_TAIL_MAX_WORDS = 6
_QUESTION_START = {"how", "why", "what", "when", "where", "which", "who", "should", "tell"}
_BEFORE_NOT_A_COMMAND = {
    "don't", "dont", "not", "never", "no", "won't", "wont", "can't", "cant", "cannot", "shouldn't", "shouldnt",
    "didn't", "didnt", "isn't", "isnt", "aren't", "arent", "should", "would", "could", "might", "may",
}
def _stop_phrases() -> list[tuple[str, ...]]:
    return sorted({tuple(p.split()) for p in _stop_words() if p}, key=len, reverse=True)

_STOP_PHRASES = _stop_phrases()


def _ends_with_stop(words: list[str]) -> bool:
    if not words or len(words) > _TAIL_MAX_WORDS or words[0] in _QUESTION_START:
        return False
    for phrase in _stop_phrases():
        n = len(phrase)
        if n > len(words) or tuple(words[-n:]) != phrase:
            continue
        before = words[:-n]
        if before and (before[-1] in _BEFORE_NOT_A_COMMAND or before[-2:] == ["do", "not"]):
            continue
        return True
    return False


def is_stop(text: str) -> bool:
    lead, trail = _polite_patterns()
    stop_words = _stop_words()
    s = _norm(clean_transcript(text))
    s = trail.sub("", lead.sub("", s)).strip()
    if s in stop_words:
        return True
    # "stop, stop" / "arrête arrête"
    parts = s.split()
    if len(parts) in (2, 3) and len(set(parts)) == 1 and parts[0] in stop_words:
        return True
    # a short line ending in a stop phrase: "Okay, that's stop now"
    return _ends_with_stop(parts)
