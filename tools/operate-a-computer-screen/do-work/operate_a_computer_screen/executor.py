"""Executor: runs validated commands as OS input (live) or records them (dry-run)."""

from __future__ import annotations

import asyncio
import time
from copy import deepcopy
from dataclasses import dataclass, field
from typing import Any, Callable

from .events import HeldState, OSEvent, plan_events, release_all
from .mapping import Mapping

INPUT_VERBS = {"move", "click", "double", "drag", "scroll", "type", "press", "hold", "release", "wait"}
ELEMENT_VERBS = {"el_press", "el_type", "el_focus"}
DEFAULT_AGENT = "assistant"


class _NullKillSwitch:
    """Default no-op kill switch when a caller does not inject one."""

    stopped: bool = False


class _MonotonicClock:
    def now(self) -> float:
        return time.monotonic()


def type_refusal(n: int, limit: int) -> str | None:
    """Why a type line of `n` characters is refused where one line types at
    most `limit`, else None."""
    if n <= limit:
        return None
    return (
        f"type of {n} characters refused: this computer types at most {limit} characters in one "
        f"type line. Nothing was typed. Split the text into type lines of at most {limit} characters each."
    )


@dataclass
class ExecResult:
    command: Any
    events: list[OSEvent] = field(default_factory=list)
    posted_t: float | None = None  # session time the last OS event was posted
    # A remote client's own clock when it posted the input (its ack's `at`),
    # comparable with frames' `captured`; None for local input.
    posted_client_t: float | None = None
    injected: bool = False
    error: str | None = None
    opened_app: str | None = None
    point: tuple[float, float] | None = None  # where the act's first pointer event went (screen points)


class Executor:
    def __init__(
        self,
        backend: Any,
        clock: Any = None,
        killswitch: Any = None,
        live: bool = False,
        cursor: Any = None,
        steps: Any = None,
        *,
        agent: str = DEFAULT_AGENT,
        client_label: str = "app client",
    ):
        self.backend = backend
        self.clock = clock if clock is not None else _MonotonicClock()
        self.killswitch = killswitch if killswitch is not None else _NullKillSwitch()
        self.live = live
        # The visible pointer of the actor acting here: it moves to each act's point before the act.
        self.cursor = cursor
        # The live edit room's step history: every act's row is kept here, refused acts too.
        self.steps = steps
        self.agent = agent
        self.client_label = client_label
        self.user_event_count: Callable[[], int] | None = None
        self.held = HeldState()
        # Where the last posted pointer event went, and where the held mouse
        # button went down: release_all lets go there.
        self.pointer: tuple[float, float] | None = None
        self.pressed_at: tuple[float, float] | None = None

    async def execute(self, cmd: Any, frame: Any) -> ExecResult:
        res = await self._execute(cmd, frame)
        if self.steps is not None:
            outcome = "refused" if res.error else "done"
            self.steps.keep(self.agent, cmd.summary(), res.point, outcome, res.error or "", cmd.reason)
        return res

    async def _execute(self, cmd: Any, frame: Any) -> ExecResult:
        res = ExecResult(cmd)
        if cmd.verb in ELEMENT_VERBS:
            # Only a client that sent the element table can act on its ids.
            res.error = "element commands need a client with an element table"
            return res
        if cmd.verb == "open" and self.live:
            # Opening apps and folders is done by the host app client.
            res.error = f"open needs the {self.client_label}"
            return res
        if cmd.verb == "copy" and self.live:
            res.error = f"copy needs the {self.client_label}"
            return res
        if cmd.verb not in INPUT_VERBS:
            res.posted_t = self.clock.now()
            return res
        limit = getattr(self.backend, "max_type_chars", None)
        if cmd.verb == "type" and limit is not None:
            # A backend that types one character at a time (Windows) takes at
            # most `limit` per line.
            res.error = type_refusal(len(cmd.args.get("text", "")), limit)
            if res.error:
                return res
        try:
            mapping = Mapping.for_frame(frame) if frame is not None else None
            res.events = plan_events(cmd, mapping, deepcopy(self.held))
        except Exception as exc:
            res.error = str(exc)
            return res
        target = next(((e.x, e.y) for e in res.events if e.x is not None and e.y is not None), None)
        res.point = target
        cursor_error = await self.show_cursor(cmd, target)
        if cursor_error:
            res.error = cursor_error
            self.release_all()
            return res
        try:
            await self._post_events(res)
        except BaseException:
            self.release_all()
            raise
        if res.error:
            self.release_all()
        res.posted_t = self.clock.now()
        res.injected = self.live and res.error is None
        return res

    async def show_cursor(self, cmd: Any, point: tuple[float, float] | None) -> str | None:
        """Move the acting actor's visible pointer to `point` (screen points) and show the line in its bubble.
        Without a point (typing) the bubble changes where the pointer already is. Returns an error text
        when the overlay is missing: the act is then refused, never done without its visible cursor."""
        if self.cursor is None:
            return None
        if point is None:
            point = self.pointer
        try:
            if point is None:
                self.cursor.say(self.agent, cmd.summary())
            else:
                await self.cursor.point(self.agent, point[0], point[1], cmd.summary())
        except Exception as exc:
            return f"agent cursor: {exc}"
        return None

    async def _post_events(self, res: ExecResult) -> None:
        prev: OSEvent | None = None
        count = self.user_event_count if self.live and res.command.verb == "type" else None
        before = count() if count is not None else 0
        posted = 0
        for index, ev in enumerate(res.events, 1):
            if self.killswitch.stopped:
                res.error = "stopped by kill switch"
                break
            if ev.kind == "sleep":
                await asyncio.sleep(ev.ms / 1000.0)
                continue
            if self.live and prev is not None and prev.kind == "mouse_move" and ev.kind == "mouse_down":
                await asyncio.sleep(0.015)  # let the target see hover before the press
            if self.killswitch.stopped:
                res.error = "stopped by kill switch"
                break
            self.backend.post(ev)
            posted = index
            if self.live and ev.kind == "unicode":
                # Backends pace each chunk synchronously. Let queued stops run
                # before the next chunk or a following command such as Enter.
                await asyncio.sleep(0)
                if self.killswitch.stopped:
                    res.error = "stopped by kill switch"
                    break
                if count is not None and count() != before:
                    res.error = "typing interrupted by user input"
                    break
            if ev.kind == "key_down" and ev.key not in self.held.keys:
                self.held.keys.append(ev.key)
            elif ev.kind == "key_up" and ev.key in self.held.keys:
                self.held.keys.remove(ev.key)
            elif ev.kind == "mouse_down":
                self.held.button = ev.button
                # `hold mouse` goes down where the last move left the pointer.
                self.pressed_at = (ev.x, ev.y) if ev.x is not None and ev.y is not None else self.pointer
            elif ev.kind == "mouse_up":
                self.held.button = None
                self.pressed_at = None
            if ev.x is not None and ev.y is not None:
                self.pointer = (ev.x, ev.y)
            prev = ev
        if self.live and res.error:
            # The CLI reports these events as posted. Omit the unsent tail.
            del res.events[posted:]

    def release_all(self) -> list[OSEvent]:
        """Let go of every held key and button: Esc twice, a stop, a failed
        line, a lost screen or the end of a run. A held mouse button is
        dragged back to where it went down and let go there, since a button
        fires where it is released. Posts even after the kill switch: it only
        lets go. A `release all` line from the planner is planned like any
        line and lets go where the pointer is."""
        back = self.pressed_at if self.held.button else None
        self.pressed_at = None
        evs = release_all(self.held)
        if back is not None:
            x, y = back
            evs = [OSEvent("mouse_drag", x, y, button=evs[0].button)] + [
                OSEvent("mouse_up", x, y, button=e.button) if e.kind == "mouse_up" else e for e in evs
            ]
            self.pointer = back
        for ev in evs:
            try:
                self.backend.post(ev)
            except Exception:
                pass
        return evs
