"""Stop everything an AI is doing: two Esc presses within a window stop it.

Pure logic plus a flag, with no product words. The window and the key rule
are DATA in read-data/kill-switch.json; a caller passes its own window only to
override the data default. Carried from Freefall src/freefall/safety/killswitch.py
(Freefall commit 2a70e25), behaviour unchanged.
"""

from __future__ import annotations

import json
import threading
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent / "read-data" / "kill-switch.json"


def default_window_s() -> float:
    return float(json.loads(DATA.read_text())["window_s"])


class KillSwitch:
    def __init__(self, window_s: float | None = None):
        self.window_s = default_window_s() if window_s is None else window_s
        self._last_esc: float | None = None
        self._stopped = threading.Event()
        self.reason: str | None = None

    def on_escape(self, t: float) -> bool:
        """Feed an Esc key-down at time t (seconds). True if this triggers the stop."""
        if self._last_esc is not None and 0 <= t - self._last_esc <= self.window_s:
            self.trigger("Esc pressed twice")
            self._last_esc = None
            return True
        self._last_esc = t
        return False

    def trigger(self, reason: str) -> None:
        if not self._stopped.is_set():
            self.reason = reason
            self._stopped.set()

    @property
    def stopped(self) -> bool:
        return self._stopped.is_set()
