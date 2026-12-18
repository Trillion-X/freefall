"""The microphone's one state: open, or paused. Paused closes it: no frame reaches the brain (R146), and the voices
stop. Pause holds: every AI's running work keeps going and its spoken output is kept and played on resume (lead
decision D6, plan talking-with-every-ai-fast-and-true-plan.md section 14a). "stop" is a separate row and cancels.

Jarhead's Pause closes the session because the meter runs per second (REDESIGN.md:1327-1347); voicemode's control
channel is one JSON line per command, so a gesture, a key or a script writes the same row as the voice
(control-channel.md:1-60).

Written three ways: the pause phrase heard (src/freefall/hearing.json `mic.pause_phrases`), the app (`mic.set`
event), or the control socket op `mic` (server/__init__.py). Resume by voice is judged on the app's device while
paused (lead decision D5): no frame leaves the app, so the brain only ever receives `open` from the app or the
control socket.
"""

from __future__ import annotations

import json
import re
import time
from importlib.resources import files

STATES = ("open", "paused")
MIC_DATA = json.loads(files("freefall").joinpath("hearing.json").read_text(encoding="utf-8"))["mic"]
PAUSE_PHRASES = frozenset(MIC_DATA["pause_phrases"])
# Sent to the app in every mic.state: the app listens on this device for these while paused (lead decision D5).
RESUME_PHRASES = list(MIC_DATA["resume_phrases"])


def phrase(text: str) -> str:
    """The utterance as lower-case words with no punctuation: "Pause." becomes "pause"."""
    return " ".join(re.sub(r"[^a-z ]", " ", text.lower()).split())


class Mic:
    def __init__(self) -> None:
        self.state = "open"
        self.how: str | None = None
        self.at: float | None = None
        self.frames_dropped = 0

    @property
    def open(self) -> bool:
        return self.state == "open"

    def set(self, state: str, how: str) -> None:
        if state not in STATES:
            raise ValueError("mic state is open or paused")
        self.state, self.how, self.at = state, how, time.time()

    def heard_pause(self, text: str) -> bool:
        """True when the whole utterance is a pause phrase: "pause the video" is not a pause."""
        return phrase(text) in PAUSE_PHRASES
