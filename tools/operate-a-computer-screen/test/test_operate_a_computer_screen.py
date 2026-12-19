"""Unit tests for operate-a-computer-screen."""

from __future__ import annotations

import asyncio
import sys
from dataclasses import dataclass
from pathlib import Path
from types import SimpleNamespace


TOOL_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOL_DIR / "do-work"))

from operate_a_computer_screen import (  # noqa: E402
    DryRunBackend,
    Executor,
    HeldState,
    Mapping,
    OSEvent,
    OUR_TAG,
    UserInputMonitor,
    VK_NAMES,
    bring_to_front,
    flags_for,
    make_input_backend,
    normalize_absolute,
    normalize_key,
    parse_combo,
    plan_events,
    release_all,
    type_refusal,
)


@dataclass
class _Cmd:
    verb: str
    args: dict
    raw: str = ""
    reason: str = ""

    def summary(self) -> str:
        return self.raw or self.verb


class _Clock:
    def __init__(self, t: float = 1.0):
        self.t = t

    def now(self) -> float:
        return self.t


class _KillSwitch:
    def __init__(self):
        self.stopped = False
        self.escapes: list[float] = []
        self.reasons: list[str] = []

    def on_escape(self, now: float) -> bool:
        self.escapes.append(now)
        if len(self.escapes) >= 2 and now - self.escapes[-2] <= 1.0:
            self.stopped = True
            return True
        return False

    def trigger(self, reason: str) -> None:
        self.stopped = True
        self.reasons.append(reason)


def test_keys_normalize_and_parse_combo():
    assert normalize_key("Command") == "cmd"
    assert normalize_key("CTRL") == "control"
    assert normalize_key("Enter") == "return"
    assert normalize_key("unknown_key_xyz") is None
    assert parse_combo("cmd+shift+t") == ["cmd", "shift", "t"]
    assert parse_combo("cmd++") == ["cmd", "+"]
    assert parse_combo("+") is None
    assert flags_for(["cmd", "shift"]) == (0x00100000 | 0x00020000)


def test_mapping_round_trip():
    frame = SimpleNamespace(
        width=1000,
        height=500,
        display=SimpleNamespace(display_id=1, x=-100.0, y=50.0, width_pt=2000.0, height_pt=1000.0),
    )
    m = Mapping.for_frame(frame)
    gx, gy = m.to_global(500, 250)
    assert gx == 901.0
    assert gy == 551.0
    assert m.to_shot(gx, gy) == (500, 250)
    assert m.to_shot(-500.0, 0.0) is None
    assert m.scale_delta(10, 20) == (20.0, 40.0)


def test_plan_events_click_press_type_and_release_all():
    m = Mapping(100, 100, 0.0, 0.0, 100.0, 100.0)
    held = HeldState()
    evs = plan_events(_Cmd("click", {"x": 10, "y": 20}), m, held)
    assert [e.kind for e in evs] == ["mouse_move", "mouse_down", "mouse_up"]

    evs_press = plan_events(_Cmd("press", {"keys": ["cmd", "c"]}), m, held)
    assert [(e.kind, e.key) for e in evs_press] == [
        ("key_down", "cmd"),
        ("key_down", "c"),
        ("key_up", "c"),
        ("key_up", "cmd"),
    ]

    evs_type = plan_events(_Cmd("type", {"text": "a" * 45}), m, held)
    assert len(evs_type) == 3
    assert "".join(e.text or "" for e in evs_type) == "a" * 45

    plan_events(_Cmd("hold", {"key": "shift"}), m, held)
    plan_events(_Cmd("hold", {"key": "mouse", "button": "left"}), m, held)
    rel = release_all(held)
    assert [(e.kind, e.key or e.button) for e in rel] == [("mouse_up", "left"), ("key_up", "shift")]
    assert held.keys == [] and held.button is None


def test_executor_dry_run_and_release_all_drags_back():
    backend = make_input_backend(live=False)
    assert isinstance(backend, DryRunBackend)
    ks = _KillSwitch()
    ex = Executor(backend, _Clock(42.0), ks, live=False)
    frame = SimpleNamespace(width=100, height=100, display=None)

    res1 = asyncio.run(ex.execute(_Cmd("move", {"x": 10, "y": 20}, "move 10 20"), frame))
    assert res1.error is None
    assert res1.posted_t == 42.0
    assert res1.injected is False

    res2 = asyncio.run(ex.execute(_Cmd("hold", {"key": "mouse", "button": "left"}, "hold mouse"), frame))
    assert res2.error is None
    assert ex.held.button == "left"
    assert ex.pressed_at == (10.5, 20.5)

    rel = ex.release_all()
    assert [e.kind for e in rel] == ["mouse_drag", "mouse_up"]
    assert (rel[-1].x, rel[-1].y) == (10.5, 20.5)


def test_executor_killswitch_and_type_limit():
    backend = DryRunBackend()
    backend.max_type_chars = 5  # type: ignore[attr-defined]
    ks = _KillSwitch()
    ex = Executor(backend, _Clock(), ks, live=False)
    res_long = asyncio.run(ex.execute(_Cmd("type", {"text": "123456"}, "type long"), None))
    assert res_long.error == type_refusal(6, 5)

    ks.stopped = True
    res_stopped = asyncio.run(ex.execute(_Cmd("type", {"text": "ok"}, "type ok"), None))
    assert res_stopped.error == "stopped by kill switch"


def test_focus_bring_to_front():
    class _FakeFront:
        def __init__(self):
            self.pid = 10
            self.activated = False

        def front_pid(self):
            return self.pid

        def activate(self, pid):
            self.activated = True
            self.pid = pid
            return True

        def open_app(self, pid):
            return False

        def bundle_id(self, pid):
            return "com.example.app"

        def app_name(self, pid):
            return "Example"

    front = _FakeFront()
    assert bring_to_front(front, 10, sleep=lambda _: None) == "already"
    assert bring_to_front(front, 20, sleep=lambda _: None) == "activate"
    assert front.activated is True


def test_user_input_monitor_ignores_tagged_and_triggers_double_esc():
    ks = _KillSwitch()
    killed = []
    seen = []
    mon = UserInputMonitor(ks, on_user_input=lambda k, c, t: seen.append((k, c)), on_kill=lambda: killed.append(True))
    mon.handle("key_down", 53, tagged=True, now=1.0)
    assert mon.user_events == 0
    mon.handle("mouse_down", None, tagged=False, now=2.0)
    assert mon.user_events == 1
    assert seen == [("mouse_down", None)]
    esc = 0x1B if sys.platform == "win32" else 53
    mon.handle("key_down", esc, tagged=False, now=3.0)
    assert not killed
    mon.handle("key_down", esc, tagged=False, now=3.2)
    assert killed == [True]
    assert OUR_TAG == 0x05C7D1FE


def test_windows_helpers():
    assert normalize_absolute(0, 0, 0, 0, 1920, 1080) == (0, 0)
    assert normalize_absolute(1919, 1079, 0, 0, 1920, 1080) == (65535, 65535)
    assert VK_NAMES["return"] == 0x0D
    assert VK_NAMES["cmd"] == 0x5B
    assert OSEvent("sleep", ms=10).describe() == "sleep(10ms)"
