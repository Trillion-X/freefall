"""Visible actor cursor: before an act moves the acting actor's pointer smoothly along a cubic Bézier curve
to the act's point and shows the act's step in a bubble, so everyone sees who is clicking and what for.
Supports N × N visibility filtering (all/none/only/hide/show, actors, groups, time-windowed until) and
infinitely customizable per-actor skins loaded from tools/agent-cursor/read-data/cursor-collection.json.
The overlay is the Swift helper in tools/agent-cursor (adopted from OpenSkydive, MIT; see
tools/agent-cursor/LICENSE-OpenSkydive)."""

from __future__ import annotations

import asyncio
import json
import os
import subprocess
from pathlib import Path
from typing import Any

from ..cursors import rows as cursor_rows

REPO = Path(__file__).resolve().parents[3]
DEFAULT_BINARY = REPO / "tools" / "agent-cursor" / "build" / "agent-cursor"
DEFAULT_COLLECTION = REPO / "tools" / "agent-cursor" / "read-data" / "cursor-collection.json"
TRAVEL_S = 0.32  # the overlay's cubic Bézier flight lands smoothly around ~0.28–0.36 s
DEFAULT_AGENT = "xdive"
VISIBILITY_MODES = frozenset({"all", "none", "only", "hide", "show"})


def load_cursor_collection(path: str | os.PathLike | None = None) -> dict[str, Any]:
    """Loads the reusable cursor skin collection JSON from `read-data/cursor-collection.json`."""
    target = Path(path) if path is not None else DEFAULT_COLLECTION
    if not target.exists():
        return {"version": 1, "defaultPreset": "xdive-indigo", "presets": {}}
    return json.loads(target.read_text(encoding="utf-8"))


class AgentCursor:
    def __init__(self, binary: str | os.PathLike | None = None):
        env_bin = os.environ.get("XDIVE_AGENT_CURSOR") or os.environ.get("FREEFALL_AGENT_CURSOR")
        self.binary = Path(binary or env_bin or DEFAULT_BINARY)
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

    def _send(self, message: dict[str, Any]) -> None:
        if self.proc is None or self.proc.poll() is not None:
            self.start()
        self.proc.stdin.write(json.dumps(message) + "\n")
        self.proc.stdin.flush()

    async def point(
        self,
        agent: str,
        x: float,
        y: float,
        text: str,
        *,
        preset: str | None = None,
        skin: dict[str, Any] | None = None,
        groups: list[str] | None = None,
        persist: bool | None = None,
        idle_timeout: float | None = None,
        duration: float | None = None,
    ) -> None:
        """An actor's act: glide `agent`'s pointer tip along a cubic Bézier curve to (x, y) in top-left
        screen points, write the cursor row (the tool's rows.py, so every actor pointer is a row anyone
        can read), then wait until it lands."""
        self.move(
            agent,
            x,
            y,
            text,
            preset=preset,
            skin=skin,
            groups=groups,
            persist=persist,
            idle_timeout=idle_timeout,
            duration=duration,
        )
        conn = cursor_rows.open_store()
        try:
            cursor_rows.put(conn, cursor_rows.ai_row(agent, x, y))
        finally:
            conn.close()
        wait_s = TRAVEL_S if duration is None else max(0.06, min(float(duration), 2.0))
        await asyncio.sleep(wait_s)

    def move(
        self,
        agent: str,
        x: float,
        y: float,
        text: str,
        *,
        preset: str | None = None,
        skin: dict[str, Any] | None = None,
        groups: list[str] | None = None,
        persist: bool | None = None,
        idle_timeout: float | None = None,
        duration: float | None = None,
    ) -> None:
        """Glide `agent`'s pointer to (x, y) without waiting and without writing rows: the finger tracker's
        pointers are person rows, written by the tracker, and move the overlay once per frame."""
        msg: dict[str, Any] = {
            "op": "point",
            "agent": agent,
            "x": float(x),
            "y": float(y),
            "text": text,
        }
        if preset is not None:
            msg["preset"] = preset
        if skin is not None:
            msg["skin"] = skin
        if groups is not None:
            msg["groups"] = list(groups)
        if persist is not None:
            msg["persist"] = bool(persist)
        if idle_timeout is not None:
            msg["idleTimeout"] = float(idle_timeout)
        if duration is not None:
            msg["duration"] = float(duration)
        self._send(msg)

    def say(self, agent: str, text: str) -> None:
        """Change the bubble of `agent` without moving its pointer (typing, keys)."""
        self._send({"op": "text", "agent": agent, "text": text})

    def style(
        self,
        agent: str = DEFAULT_AGENT,
        *,
        preset: str | None = None,
        skin: dict[str, Any] | None = None,
        groups: list[str] | None = None,
        persist: bool | None = None,
        idle_timeout: float | None = None,
    ) -> None:
        """Customize an actor's cursor preset, skin (shape/fill/glow/trail/label/scale), groups, or persistence."""
        msg: dict[str, Any] = {"op": "style", "agent": agent}
        if preset is not None:
            msg["preset"] = preset
        if skin is not None:
            msg["skin"] = skin
        if groups is not None:
            msg["groups"] = list(groups)
        if persist is not None:
            msg["persist"] = bool(persist)
        if idle_timeout is not None:
            msg["idleTimeout"] = float(idle_timeout)
        self._send(msg)

    def group(self, agent: str, groups: list[str]) -> None:
        """Assign N × N visibility groups to `agent`."""
        self._send({"op": "group", "agent": agent, "groups": list(groups)})

    def visibility(
        self,
        mode: str,
        *,
        actors: list[str] | None = None,
        groups: list[str] | None = None,
        until: float | None = None,
    ) -> None:
        """Apply an N × N cursor visibility rule (`all`, `none`, `only`, `hide`, `show`),
        optionally scoped to `actors`, `groups`, and/or a Unix epoch `until` timestamp."""
        if mode not in VISIBILITY_MODES:
            raise ValueError(f"invalid visibility mode {mode!r}; expected one of {sorted(VISIBILITY_MODES)}")
        msg: dict[str, Any] = {"op": "visibility", "mode": mode}
        if actors is not None:
            msg["actors"] = list(actors)
        if groups is not None:
            msg["groups"] = list(groups)
        if until is not None:
            msg["until"] = float(until)
        self._send(msg)

    def hide(self, agent: str = DEFAULT_AGENT) -> None:
        self._send({"op": "hide", "agent": agent})

    @staticmethod
    def list_presets(path: str | os.PathLike | None = None) -> dict[str, dict[str, Any]]:
        """Returns all named presets from `tools/agent-cursor/read-data/cursor-collection.json`."""
        return dict(load_cursor_collection(path).get("presets", {}))

    def close(self) -> None:
        if self.proc is not None and self.proc.poll() is None:
            self.proc.stdin.close()
            self.proc.wait(timeout=5)
        self.proc = None
