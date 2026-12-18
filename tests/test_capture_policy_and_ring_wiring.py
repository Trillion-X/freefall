"""Tests for V79-6 + V79-9 canonical capture-the-screen wiring in xdive.

Verifies:
1. `brain_tools.json` declares `capture-the-screen` as `"from": "registry"` with
   `do-work/capture_the_screen/*.py` and `read-data/capture-policy.json`, and canonical
   `capture_the_screen` imports cleanly via `tools_root` and `FREEFALL_TOOL_REGISTRY`.
2. Adaptive resolution selection (1024px routine vs 1280px detail/annotation),
   0-1000 coordinate round-trip across resolution switches and multi-monitor displays,
   and click-retry exponential backoff + automatic resolution escalation.
3. 30 Hz local `ChangedFrameRingBuffer` -> 2 FPS duplex cloud Live pacing preserves
   10/10 rapid 100 ms UI events through xdive's thin `DuplexFrameBridge` glue while
   strictly respecting the <= 2 FPS cloud rate limit.
"""

from __future__ import annotations

import asyncio
import json
import shutil
from importlib.resources import files
from pathlib import Path

import pytest
from PIL import Image, ImageDraw

from xdive import capture_policy, screen, tools_root
from xdive.screen import DuplexFrameBridge, FrameRing
from xdive.types import DisplayGeometry, Frame


def _canonical_tool_available() -> bool:
    try:
        capture_policy.capture_tool_root(require_policy=True)
    except FileNotFoundError:
        return False
    return True


_REQUIRES_CANONICAL_TOOL = pytest.mark.skipif(
    not _canonical_tool_available(),
    reason="canonical tools/capture-the-screen (with policy.py) unavailable via tools_root or FREEFALL_TOOL_REGISTRY",
)


def _make_canvas(width: int = 1920, height: int = 1200, bg: tuple[int, int, int] = (24, 28, 36)) -> Image.Image:
    return Image.new("RGB", (width, height), bg)


def _make_event_frame(event_idx: int, width: int = 1920, height: int = 1200) -> Image.Image:
    """Create a 1920x1200 frame with a distinct bright localized badge for `event_idx` (0..9)."""
    img = _make_canvas(width, height)
    draw = ImageDraw.Draw(img)
    col = event_idx % 5
    row = event_idx // 5
    x0 = 120 + col * 340
    y0 = 160 + row * 480
    color = (240, 80 + (event_idx * 17) % 160, 60 + (event_idx * 29) % 180)
    draw.rectangle([x0, y0, x0 + 220, y0 + 140], fill=color, outline=(255, 255, 255), width=4)
    return img


class _FakeDuplexLiveBackend:
    """Minimal LiveBackend test double recording frames sent by DuplexFrameBridge."""

    def __init__(self) -> None:
        self.sent: list[tuple[Frame, str]] = []

    async def send_frame(self, frame: Frame, note: str = "") -> bool:
        self.sent.append((frame, note))
        return True


# ---------------------------------------------------------------- 1. manifest & canonical import wiring
def test_brain_tools_declares_capture_the_screen_from_registry():
    rows = json.loads(files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8"))["tools"]
    entry = rows["capture-the-screen"]
    assert entry["from"] == "registry"
    assert "do-work/capture_the_screen/*.py" in entry["files"]
    assert "read-data/capture-policy.json" in entry["files"]


def test_missing_canonical_tool_fails_closed(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    empty_tools = tmp_path / "empty-tools"
    empty_tools.mkdir()
    empty_reg = tmp_path / "empty-registry"
    empty_reg.mkdir()
    monkeypatch.setattr(tools_root, "root", lambda: empty_tools)
    monkeypatch.setenv("FREEFALL_TOOL_REGISTRY", str(empty_reg))

    with pytest.raises(FileNotFoundError, match="capture-the-screen"):
        capture_policy.capture_tool_root(require_policy=True)


@_REQUIRES_CANONICAL_TOOL
def test_canonical_capture_tool_imports_via_registry_and_tools_root(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    # 1. Verify import via current resolution (FREEFALL_TOOL_REGISTRY or tools_root)
    canonical_root = capture_policy.capture_tool_root(require_policy=True)
    policy_mod = capture_policy.policy_module()
    ring_mod = capture_policy.ring_buffer_module()
    capturer_mod = capture_policy.capturer_module()

    assert Path(policy_mod.__file__).resolve().is_relative_to(canonical_root)
    assert Path(ring_mod.__file__).resolve().is_relative_to(canonical_root)
    assert Path(capturer_mod.__file__).resolve().is_relative_to(canonical_root)
    assert hasattr(capturer_mod.Capturer, "set_resolution_mode")
    assert capture_policy.policy_path().is_file()

    # 2. Verify staged app-bundle resolution via tools_root.root() with FREEFALL_TOOL_REGISTRY unset
    staged_tools = tmp_path / "staged-tools"
    staged_tool = staged_tools / "capture-the-screen"
    shutil.copytree(canonical_root / "do-work" / "capture_the_screen", staged_tool / "do-work" / "capture_the_screen")
    (staged_tool / "read-data").mkdir(parents=True)
    shutil.copy2(
        canonical_root / "read-data" / "capture-policy.json", staged_tool / "read-data" / "capture-policy.json"
    )

    monkeypatch.delenv("FREEFALL_TOOL_REGISTRY", raising=False)
    monkeypatch.setattr(tools_root, "root", lambda: staged_tools)

    assert capture_policy.capture_tool_root(require_policy=True) == staged_tool.resolve()
    staged_policy = capture_policy.policy_module()
    assert Path(staged_policy.__file__).resolve().is_relative_to(staged_tool.resolve())
    loaded = capture_policy.load_capture_policy()
    assert loaded["resolution"]["tiers"]["routine"]["max_edge_px"] == 1024
    assert loaded["resolution"]["tiers"]["detail"]["max_edge_px"] == 1280

    # 3. Verify xdive.screen re-exports the thin glue cleanly
    assert screen.select_resolution is capture_policy.select_resolution
    assert screen.DuplexFrameBridge is DuplexFrameBridge


# ---------------------------------------------------------------- 2. adaptive resolution, 0-1000 coords, click-retry
@_REQUIRES_CANONICAL_TOOL
def test_adaptive_resolution_coordinate_round_trip_and_click_retry():
    # Adaptive resolution selection: 1024px routine vs 1280px detail/annotation
    routine = capture_policy.select_resolution("routine")
    detail = capture_policy.select_resolution("detail")
    annotation = capture_policy.select_resolution("annotation")

    assert (routine.tier, routine.max_edge_px, routine.jpeg_quality) == ("routine", 1024, 70)
    assert (detail.tier, detail.max_edge_px, detail.jpeg_quality) == ("detail", 1280, 80)
    assert (annotation.tier, annotation.max_edge_px, annotation.jpeg_quality) == ("annotation", 1280, 85)

    assert capture_policy.select_max_edge() == 1024
    assert capture_policy.select_max_edge(task="observe") == 1024
    assert capture_policy.select_max_edge(task="ocr") == 1280
    assert capture_policy.select_max_edge(task="click") == 1280
    assert capture_policy.select_max_edge("routine", detail=True) == 1280
    assert capture_policy.select_max_edge("routine", annotate=True) == 1280
    assert capture_policy.select_max_edge("routine", retry_attempt=1) == 1280

    # 0-1000 normalized coordinates stay invariant across 1024px <-> 1280px resolution switches
    mapper = capture_policy.make_coordinate_mapper()
    secondary_display = DisplayGeometry(
        display_id=2, x=-1920.0, y=100.0, width_pt=1920.0, height_pt=1200.0, scale=2.0, is_main=False
    )

    target_nx, target_ny = 375.0, 625.0
    px_1024, py_1024 = mapper.to_frame_pixels(target_nx, target_ny, 1024, 640)
    px_1280, py_1280 = mapper.to_frame_pixels(target_nx, target_ny, 1280, 800)
    assert (px_1024, py_1024) == (384, 400)
    assert (px_1280, py_1280) == (480, 500)

    rt_1024 = mapper.from_frame_pixels(px_1024, py_1024, 1024, 640)
    rt_1280 = mapper.from_frame_pixels(px_1280, py_1280, 1280, 800)
    assert rt_1024.x == pytest.approx(target_nx, abs=1.0)
    assert rt_1024.y == pytest.approx(target_ny, abs=1.0)
    assert rt_1280.x == pytest.approx(target_nx, abs=1.0)
    assert rt_1280.y == pytest.approx(target_ny, abs=1.0)

    # Multi-monitor negative-origin round-trip
    gx, gy = mapper.to_display_points(target_nx, target_ny, secondary_display)
    assert (gx, gy) == (-1200.0, 850.0)
    rt_disp = mapper.from_display_points(gx, gy, secondary_display)
    assert rt_disp.x == pytest.approx(target_nx, abs=1e-3)
    assert rt_disp.y == pytest.approx(target_ny, abs=1e-3)

    # Frame pixel -> display points gives identical global coordinate from 1024px and 1280px frames
    assert mapper.frame_pixels_to_display_points(px_1024, py_1024, 1024, 640, secondary_display) == (gx, gy)
    assert mapper.frame_pixels_to_display_points(px_1280, py_1280, 1280, 800, secondary_display) == (gx, gy)

    # NormalizedBox conversion
    box = capture_policy.normalized_box(100.0, 200.0, 500.0, 600.0)
    assert mapper.box_to_frame_pixels(box, 1024, 640) == (102, 128, 512, 384)
    assert mapper.box_to_display_points(box, secondary_display) == (-1728.0, 340.0, -960.0, 820.0)

    # Click-retry exponential backoff + automatic escalation to 1280px annotation tier
    retry = capture_policy.make_click_retry_policy()
    schedule = retry.schedule("no_screen_change", current_mode="routine")
    assert len(schedule) == 3
    assert schedule[0].should_retry is True
    assert schedule[0].next_attempt == 2
    assert schedule[0].delay_ms == 250.0
    assert (schedule[0].resolution.tier, schedule[0].resolution.max_edge_px) == ("annotation", 1280)

    assert schedule[1].should_retry is True
    assert schedule[1].next_attempt == 3
    assert schedule[1].delay_ms == 500.0
    assert (schedule[1].resolution.tier, schedule[1].resolution.max_edge_px) == ("annotation", 1280)

    assert schedule[2].should_retry is False
    assert schedule[2].reason == "max_attempts_exhausted"

    # Non-retryable failure fails closed immediately
    for non_retryable in ("person_busy", "permission_denied", "ambiguous_target", "aborted"):
        dec = retry.decide(1, non_retryable, current_mode="routine")
        assert dec.should_retry is False
        assert dec.delay_ms == 0.0
        assert dec.reason == f"non_retryable:{non_retryable}"

    # Bridge click-retry helper escalates active bridge resolution automatically
    bridge = DuplexFrameBridge(sample_hz=30.0, cloud_fps=2.0)
    assert bridge.resolution.max_edge_px == 1024
    escalated = bridge.decide_click_retry(1, "no_screen_change")
    assert escalated.should_retry is True
    assert bridge.resolution.tier == "annotation"
    assert bridge.resolution.max_edge_px == 1280


# ---------------------------------------------------------------- 3. 30 Hz ring -> 2 FPS duplex 10/10 rapid events
@_REQUIRES_CANONICAL_TOOL
def test_30hz_ring_buffer_to_2fps_duplex_preserves_all_10_rapid_events():
    asyncio.run(_run_30hz_to_2fps_rapid_events())


async def _run_30hz_to_2fps_rapid_events() -> None:
    display = DisplayGeometry(display_id=1, x=0.0, y=0.0, width_pt=1920.0, height_pt=1200.0, scale=2.0)
    ring = FrameRing(32)
    bridge = DuplexFrameBridge(sample_hz=30.0, cloud_fps=2.0, ring=ring, resolution_mode="routine")
    backend = _FakeDuplexLiveBackend()

    assert bridge.sample_hz == 30.0
    assert bridge.cloud_fps == 2.0
    assert bridge.resolution.max_edge_px == 1024

    idle = _make_canvas(1920, 1200)
    event_images = [_make_event_frame(i, 1920, 1200) for i in range(10)]

    # 10 rapid 100 ms (3 frames at 30 Hz) events placed off the 0.5 s cloud clock boundaries
    # so naive 2 FPS polling would miss them, while 30 Hz ChangedFrameRingBuffer catches 10/10.
    event_starts = [1.20 + i * 0.60 for i in range(10)]
    event_duration_s = 0.10  # 3 frames at 30 Hz

    dt = 1.0 / 30.0
    total_frames = int(8.0 * 30)  # 8 seconds @ 30 Hz = 240 local frames

    for step in range(total_frames):
        t = round(step * dt, 6)
        active_event: int | None = None
        for idx, start_t in enumerate(event_starts):
            if start_t - 1e-6 <= t < start_t + event_duration_s - 1e-6:
                active_event = idx
                break

        if active_event is not None:
            img = event_images[active_event]
            meta = {"event_id": f"rapid-{active_event + 1}"}
        else:
            img = idle
            meta = {"event_id": "idle"}

        bridge.ingest(img, t, display=display, meta=meta)
        await bridge.send_due_to_live(backend, t, allow_heartbeat=False)

    # Flush any final pending keyframe after the stream ends (still paced at 2 FPS)
    flush_t = 8.0
    for _ in range(4):
        flush_t = round(flush_t + 0.5, 6)
        emitted = await bridge.send_due_to_live(backend, flush_t, allow_heartbeat=False)
        if emitted is None and bridge.pending_count() == 0:
            break

    emitted_frames = [frame for frame, _ in backend.sent]
    assert len(emitted_frames) >= 11  # initial frame + 10 rapid events

    # Every emitted frame is a canonical xdive Frame pushed into xdive.screen.FrameRing
    for frame in emitted_frames:
        assert isinstance(frame, Frame)
        assert max(frame.width, frame.height) == 1024
        assert frame.jpeg.startswith(b"\xff\xd8")

    # All 10/10 rapid events preserved in exact order with zero dropped events
    captured_rapid_ids = [
        f.meta.get("event_id") for f in emitted_frames if str(f.meta.get("event_id", "")).startswith("rapid-")
    ]
    assert captured_rapid_ids == [f"rapid-{i}" for i in range(1, 11)]
    assert bridge.stats["ingested"] == total_frames
    assert bridge.stats["dropped_keyframes"] == 0

    # Strict <= 2.0 FPS duplex cloud emission pacing (>= 0.5 s between emitted frames)
    emitted_ts = [float(f.meta["emitted_t"]) for f in emitted_frames]
    for prev_t, curr_t in zip(emitted_ts, emitted_ts[1:]):
        assert (curr_t - prev_t) >= 0.5 - 1e-6

    # FrameRing received the exact same emitted frames
    ring_rapid_ids = [
        f.meta.get("event_id") for f in ring.latest(32) if str(f.meta.get("event_id", "")).startswith("rapid-")
    ]
    assert ring_rapid_ids == [f"rapid-{i}" for i in range(1, 11)]

    # Escalating to detail tier switches newly ingested frames cleanly to 1280px
    bridge.set_resolution("detail")
    assert bridge.resolution.max_edge_px == 1280
    detail_img = _make_event_frame(0, 1920, 1200)
    bridge.ingest(detail_img, 12.0, display=display, meta={"event_id": "detail-check"})
    detail_frame = await bridge.send_due_to_live(backend, 12.5, allow_heartbeat=False)
    assert detail_frame is not None
    assert max(detail_frame.width, detail_frame.height) == 1280
    assert detail_frame.meta["resolution_tier"] == "detail"
