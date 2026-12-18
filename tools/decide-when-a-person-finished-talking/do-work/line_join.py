"""A line the person paused in is held, and their next words join it.

A line the end-of-turn model did not call finished (decide-when-a-person-finished-talking do-work/end_of_turn.py) is held here; the words said again
before the hold is due are joined to it, so one sentence said in pieces goes to the agent once. The hold
is released by the caller once the person is quiet and nothing is being transcribed (session.py
release_held). This class holds no audio clock and no delivery: it only keeps what is held and when it is due.
The window is hearing.json `line_join.join_window_ms`.
"""

from __future__ import annotations


class LineJoin:
    def __init__(self, window_s: float):
        self.window_s = window_s
        self.text = ""
        self.pcm = b""
        self.due: float | None = None

    def join(self, text: str, pcm: bytes) -> tuple[str, bytes]:
        """The held words and audio in front of these; the hold is taken, so nothing is held afterwards."""
        if self.due is None:
            return text, pcm
        held_text, held_pcm = self.take()
        return f"{held_text} {text}".strip(), held_pcm + pcm

    def hold(self, text: str, pcm: bytes, now: float) -> None:
        self.text, self.pcm, self.due = text, pcm, now + self.window_s

    def wait_s(self, now: float) -> float | None:
        """Seconds until the hold is due (0 when it is), or None when nothing is held."""
        return None if self.due is None else max(0.0, self.due - now)

    def take(self) -> tuple[str, bytes]:
        text, pcm = self.text, self.pcm
        self.text, self.pcm, self.due = "", b"", None
        return text, pcm
