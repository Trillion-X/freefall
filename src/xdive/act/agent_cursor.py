"""Visible AI cursor: before an act moves the acting AI's pointer to the act's
point and shows the act's step in a bubble, so the person sees who is clicking
and what for. The overlay is the Swift helper in tools/agent-cursor (adopted
from OpenSkydive, MIT; see tools/agent-cursor/LICENSE-OpenSkydive)."""

from __future__ import annotations

import asyncio
import json
import os
import subprocess
from pathlib import Path

from ..cursors import rows as cursor_rows

REPO = Path(__file__).resolve().parents[3]
DEFAULT_BINARY = REPO / "tools" / "agent-cursor" / "build" / "agent-cursor"
TRAVEL_S = 0.32  # the overlay's move animation is 0.28 s; the act waits for it to land
DEFAULT_AGENT = "Freefall"


class AgentCursor:
    def __init__(self, binary: str | os.PathLike | None = None):
        self.binary = Path(binary or os.environ.get("FREEFALL_AGENT_CURSOR") or DEFAULT_BINARY)
        self.proc: subprocess.Popen | None = None

    def start(self) -> None:
        if self.proc is not None and self.proc.poll() is None:
            return
        if not self.binary.exists():
            raise FileNotFoundError(f"agent cursor helper not built: {self.binary} (run tools/agent-cursor/build.sh)")
        self.proc = subprocess.Popen(
            [str(self.binary)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
        ready = self.proc.stdout.readline().strip()
        if ready != "ready":
            raise RuntimeError(f"agent cursor helper did not start (said {ready!r})")

    def _send(self, message: dict) -> None:
        if self.proc is None or self.proc.poll() is not None:
            self.start()
        self.proc.stdin.write(json.dumps(message) + "\n")
        self.proc.stdin.flush()

    async def point(self, agent: str, x: float, y: float, text: str) -> None:
        """An AI's act: move `agent`'s pointer tip to (x, y) in top-left screen points, write the AI's cursor row
        (the tool's rows.py, so every AI pointer is a row a person or AI can read), then wait until it lands."""
        self.move(agent, x, y, text)
        conn = cursor_rows.open_store()
        try:
            cursor_rows.put(conn, cursor_rows.ai_row(agent, x, y))
        finally:
            conn.close()
        await asyncio.sleep(TRAVEL_S)

    def move(self, agent: str, x: float, y: float, text: str) -> None:
        """Draw `agent`'s pointer at (x, y) without waiting and without writing rows: the finger tracker's pointers
        are person rows, written by the tracker, and move the overlay once per frame."""
        self._send({"op": "point", "agent": agent, "x": float(x), "y": float(y), "text": text})

    def say(self, agent: str, text: str) -> None:
        """Change the bubble of `agent` without moving its pointer (typing, keys)."""
        self._send({"op": "text", "agent": agent, "text": text})

    def hide(self, agent: str = DEFAULT_AGENT) -> None:
        self._send({"op": "hide", "agent": agent})

    def close(self) -> None:
        if self.proc is not None and self.proc.poll() is None:
            self.proc.stdin.close()
            self.proc.wait(timeout=5)
        self.proc = None
