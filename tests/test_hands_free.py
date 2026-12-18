"""His hands win (V12-2): an act line refuses while the person's mouse or keys are in use.

Rule source: Kevin-Liu-01/Jarhead README:394 (1.5 s busy after a human key, click or scroll) and
packages/hands/src/lease.ts:14-16. Freefall's own 1.5 s: brain/loop.py:2276.
"""

import asyncio
import time

from freefall.server.dispatch import RECOVERY_HINTS, recoverable
from freefall.server.hands import BUSY_S, hands_free, human_idle_s


class Clock:
    def now(self):
        return time.monotonic()


class FakeSession:
    def __init__(self, state):
        self.state = state
        self.clock = Clock()
        self.events = []

    async def emit(self, kind, **data):
        self.events.append((kind, data))


def run(coro):
    return asyncio.run(coro)


def test_no_report_means_free():
    s = FakeSession({})
    assert run(hands_free(s)) is True
    assert s.events == []


def test_malformed_reports_are_no_report():
    for bad in (True, "0.2", -1.0, float("nan"), None):
        assert human_idle_s({"human_idle_s": bad}) is None
        assert run(hands_free(FakeSession({"human_idle_s": bad}))) is True


def test_recent_input_refuses_after_busy_window():
    s = FakeSession({"human_idle_s": 0.2})
    started = time.perf_counter()
    assert run(hands_free(s)) is False
    elapsed = time.perf_counter() - started
    assert BUSY_S <= elapsed < BUSY_S + 0.3, elapsed
    assert [kind for kind, _ in s.events] == ["pointer.taken"]


def test_input_that_clears_during_wait_is_free():
    s = FakeSession({"human_idle_s": 0.2})

    async def clear_later():
        await asyncio.sleep(0.3)
        s.state["human_idle_s"] = 2.0

    async def go():
        return await asyncio.gather(hands_free(s), clear_later())

    assert run(go())[0] is True


def test_refusal_is_a_recoverable_hint_in_every_mode():
    error = "user_hands_on: the person is using the mouse or keyboard; nothing was posted"
    for mode in ("background", "dry-run", "drive"):
        assert recoverable(error, mode) == RECOVERY_HINTS["user_hands_on"]
    assert "Nothing was posted" in RECOVERY_HINTS["user_hands_on"]
