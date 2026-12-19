"""Palm-normalized adaptive gesture tracking, pose dwell gates, 9-point affine gaze
calibration, and per-profile gesture-to-action bindings.

Mathematical smoothing, hysteresis, dwell gates, and least-squares gaze calibration ported
from `gesture-pilot` (MIT License, Copyright (c) 2026 Deen Dabbagh):
- `PalmNormalizedTracker` (`Gesture.hpp` `GPTracker`):
  - Active-zone crop `x = clamp((tip.x - 0.18) / 0.64, 0, 1)`, `y = clamp((tip.y - 0.15) / 0.65, 0, 1)`
  - 5-frame open-hand ready gate (`gap > 0.55`)
  - Pinch hysteresis: `< 0.32` for 3 frames -> DOWN; `> 0.52` while held -> UP
  - 2-finger vertical scroll with 4-frame entry deadzone (`gap > 0.55`, `dy = clamp(int((last_y - tip.y) * 1400), -70, 70)`, `abs(dy) >= 4`)
  - Deadzone `d > 0.004` + velocity-adaptive gain `k = clamp(d * 5.0, 0.22, 0.72)`
- `PoseGate` (`Controls.hpp`): 0.75s palm pause dwell, 0.28s middle-pinch action dwell
- `AffineGazeCalibrator` (`Controls.hpp` `Gaze`): 9-point least-squares affine fit with
  degeneracy rejection (`det < 1e-9 or det < 0.08 * xx * yy`) and residual gate (`mean_err < 0.19`)
- `TargetCapture` & `GazeAccuracy` (`Controls.hpp`)
- `GestureBindingTable`: pure DATA default bindings (`read-data/default-gestures.json`)
  with per-profile custom overrides and fail-closed disable support.
"""

from __future__ import annotations

import copy
import json
import math
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any, Sequence

DEFAULT_BINDINGS_PATH = Path(__file__).resolve().parents[1] / "read-data" / "default-gestures.json"


def _clamp(value: float, lo: float, hi: float) -> float:
    return lo if value < lo else hi if value > hi else value


@dataclass(slots=True)
class Point:
    """2D normalized point (top-left origin, mirrored camera coordinates)."""

    x: float = 0.0
    y: float = 0.0

    def as_tuple(self) -> tuple[float, float]:
        return (self.x, self.y)


GPPoint = Point


class GestureAction(str, Enum):
    IDLE = "idle"
    MOVE = "move"
    DOWN = "down"
    DRAG = "drag"
    UP = "up"
    SCROLL = "scroll"


@dataclass(slots=True)
class GestureEvent:
    action: GestureAction
    point: Point
    dy: int = 0


def palm_normalized_gap(
    thumb_tip: Point | tuple[float, float],
    finger_tip: Point | tuple[float, float],
    wrist: Point | tuple[float, float],
    middle_mcp: Point | tuple[float, float],
    *,
    aspect: float = 1.0,
) -> float:
    """Compute thumb-to-finger distance in palm widths (wrist -> middle MCP)."""
    ax, ay = thumb_tip.as_tuple() if isinstance(thumb_tip, Point) else thumb_tip
    bx, by = finger_tip.as_tuple() if isinstance(finger_tip, Point) else finger_tip
    wx, wy = wrist.as_tuple() if isinstance(wrist, Point) else wrist
    mx, my = middle_mcp.as_tuple() if isinstance(middle_mcp, Point) else middle_mcp

    palm = math.hypot((wx - mx) * aspect, wy - my)
    if palm <= 1e-9:
        return 0.0
    return math.hypot((ax - bx) * aspect, ay - by) / palm


class PalmNormalizedTracker:
    """Velocity-adaptive palm-normalized cursor, pinch hysteresis, and 2-finger scroll tracker."""

    CROP_X_OFFSET = 0.18
    CROP_X_SPAN = 0.64
    CROP_Y_OFFSET = 0.15
    CROP_Y_SPAN = 0.65

    OPEN_GAP = 0.55
    READY_FRAMES = 5
    PINCH_DOWN_GAP = 0.32
    PINCH_DOWN_FRAMES = 3
    PINCH_UP_GAP = 0.52
    SCROLL_DEADZONE_FRAMES = 4
    SCROLL_SCALE = 1400.0
    SCROLL_CLAMP = 70
    SCROLL_MIN_DY = 4
    MOVE_DEADZONE = 0.004
    GAIN_SLOPE = 5.0
    GAIN_MIN = 0.22
    GAIN_MAX = 0.72

    def __init__(self) -> None:
        self.cursor: Point = Point(0.0, 0.0)
        self.ready: bool = False
        self.held: bool = False
        self.scrolling: bool = False
        self.open_frames: int = 0
        self.closed_frames: int = 0
        self.spread_frames: int = 0
        self.last_y: float = 0.0

    def reset(self) -> GestureEvent:
        """Reset tracking state (emits UP if a pinch was held so no drag stays stuck)."""
        ev = GestureEvent(GestureAction.UP if self.held else GestureAction.IDLE, Point(self.cursor.x, self.cursor.y))
        self.cursor = Point(0.0, 0.0)
        self.ready = False
        self.held = False
        self.scrolling = False
        self.open_frames = 0
        self.closed_frames = 0
        self.spread_frames = 0
        self.last_y = 0.0
        return ev

    def feed(self, tip: Point | tuple[float, float], gap: float, two_fingers: bool = False) -> GestureEvent:
        """Feed one normalized fingertip sample + palm-width pinch gap + two-finger spread flag."""
        tx, ty = tip.as_tuple() if isinstance(tip, Point) else (float(tip[0]), float(tip[1]))
        target = Point(
            _clamp((tx - self.CROP_X_OFFSET) / self.CROP_X_SPAN, 0.0, 1.0),
            _clamp((ty - self.CROP_Y_OFFSET) / self.CROP_Y_SPAN, 0.0, 1.0),
        )

        if not self.ready:
            self.cursor = target
            self.open_frames = self.open_frames + 1 if gap > self.OPEN_GAP else 0
            self.ready = self.open_frames >= self.READY_FRAMES
            return GestureEvent(
                GestureAction.MOVE if self.ready else GestureAction.IDLE,
                Point(self.cursor.x, self.cursor.y),
            )

        if self.held and gap > self.PINCH_UP_GAP:
            self.held = False
            self.closed_frames = 0
            return GestureEvent(GestureAction.UP, Point(self.cursor.x, self.cursor.y))

        if not self.held and two_fingers and gap > self.OPEN_GAP:
            self.closed_frames = 0
            self.spread_frames += 1
            if self.spread_frames < self.SCROLL_DEADZONE_FRAMES:
                return GestureEvent(GestureAction.IDLE, Point(self.cursor.x, self.cursor.y))
            if not self.scrolling:
                self.scrolling = True
                self.last_y = ty
            dy = int(_clamp(int((self.last_y - ty) * self.SCROLL_SCALE), -self.SCROLL_CLAMP, self.SCROLL_CLAMP))
            if abs(dy) < self.SCROLL_MIN_DY:
                return GestureEvent(GestureAction.IDLE, Point(self.cursor.x, self.cursor.y))
            self.last_y = ty
            return GestureEvent(GestureAction.SCROLL, Point(self.cursor.x, self.cursor.y), dy=dy)

        self.spread_frames = 0
        self.scrolling = False

        if not self.held and gap < self.PINCH_DOWN_GAP:
            self.closed_frames += 1
            if self.closed_frames >= self.PINCH_DOWN_FRAMES:
                self.held = True
                return GestureEvent(GestureAction.DOWN, Point(self.cursor.x, self.cursor.y))
            return GestureEvent(GestureAction.IDLE, Point(self.cursor.x, self.cursor.y))

        self.closed_frames = 0
        d = math.hypot(target.x - self.cursor.x, target.y - self.cursor.y)
        if d > self.MOVE_DEADZONE:
            k = _clamp(d * self.GAIN_SLOPE, self.GAIN_MIN, self.GAIN_MAX)
            self.cursor.x += k * (target.x - self.cursor.x)
            self.cursor.y += k * (target.y - self.cursor.y)

        return GestureEvent(
            GestureAction.DRAG if self.held else GestureAction.MOVE,
            Point(self.cursor.x, self.cursor.y),
        )


class Pose(str, Enum):
    NONE = "none"
    PALM = "palm"
    MIDDLE_PINCH = "middle_pinch"


class PoseGate:
    """Dwell-gated pose detector (0.75s palm pause / 0.28s pinch action; fires once per hold)."""

    PALM_DWELL_S = 0.75
    PINCH_DWELL_S = 0.28

    def __init__(self, *, dwell_overrides: dict[str, float] | None = None) -> None:
        self.current: str = Pose.NONE.value
        self.since: float = 0.0
        self.fired: bool = False
        self._dwells: dict[str, float] = {
            Pose.PALM.value: self.PALM_DWELL_S,
            Pose.MIDDLE_PINCH.value: self.PINCH_DWELL_S,
        }
        if dwell_overrides:
            for k, v in dwell_overrides.items():
                self._dwells[str(k)] = float(v)

    def dwell_for(self, pose: Pose | str) -> float:
        key = pose.value if isinstance(pose, Pose) else str(pose)
        return self._dwells.get(key, self.PINCH_DWELL_S)

    def update(self, pose: Pose | str, now: float) -> bool:
        """Return True on the single frame when `pose` crosses its dwell threshold."""
        key = pose.value if isinstance(pose, Pose) else str(pose)
        ts = float(now)
        if self.current != key:
            self.current = key
            self.since = ts
            self.fired = False
        if key == Pose.NONE.value or self.fired:
            return False
        if (ts - self.since) + 1e-9 < self.dwell_for(key):
            return False
        self.fired = True
        return True

    def reset(self) -> None:
        self.current = Pose.NONE.value
        self.since = 0.0
        self.fired = False


class AffineGazeCalibrator:
    """9-point least-squares affine mapping from binocular pupil offsets to display coordinates."""

    MIN_DET = 1e-9
    MIN_CONDITION_RATIO = 0.08
    MAX_MEAN_ERROR = 0.19

    def __init__(self) -> None:
        self.samples: list[Point] = [Point(0.0, 0.0) for _ in range(9)]
        self.mean: Point = Point(0.0, 0.0)
        self.x_axis: Point = Point(0.0, 0.0)
        self.y_axis: Point = Point(0.0, 0.0)
        self.ready: bool = False
        self.mean_error: float | None = None

    @staticmethod
    def target(index: int) -> Point:
        if not 0 <= index < 9:
            raise ValueError(f"calibration target index must be in 0..8, got {index}")
        return Point(0.1 + 0.4 * (index % 3), 0.1 + 0.4 * (index // 3))

    def set_sample(self, index: int, sample: Point | tuple[float, float]) -> None:
        if not 0 <= index < 9:
            raise ValueError(f"calibration sample index must be in 0..8, got {index}")
        pt = sample if isinstance(sample, Point) else Point(float(sample[0]), float(sample[1]))
        self.samples[index] = Point(pt.x, pt.y)

    def predict(self, sample: Point | tuple[float, float]) -> Point:
        px, py = sample.as_tuple() if isinstance(sample, Point) else (float(sample[0]), float(sample[1]))
        x = px - self.mean.x
        y = py - self.mean.y
        return Point(
            _clamp(0.5 + x * self.x_axis.x + y * self.x_axis.y, 0.0, 1.0),
            _clamp(0.5 + x * self.y_axis.x + y * self.y_axis.y, 0.0, 1.0),
        )

    def fit(self, samples: Sequence[Point | tuple[float, float]] | None = None) -> bool:
        """Fit 9-point affine calibration. Rejects degenerate/collinear samples (`det < 0.08 * xx * yy`)."""
        if samples is not None:
            if len(samples) != 9:
                raise ValueError(f"expected exactly 9 calibration samples, got {len(samples)}")
            for i, s in enumerate(samples):
                self.set_sample(i, s)

        self.ready = False
        self.mean_error = None
        mx = sum(p.x for p in self.samples) / 9.0
        my = sum(p.y for p in self.samples) / 9.0
        self.mean = Point(mx, my)

        xx = xy = yy = xu = xv = yu = yv = 0.0
        for i in range(9):
            t = self.target(i)
            x = self.samples[i].x - mx
            y = self.samples[i].y - my
            xx += x * x
            xy += x * y
            yy += y * y
            xu += x * (t.x - 0.5)
            xv += x * (t.y - 0.5)
            yu += y * (t.x - 0.5)
            yv += y * (t.y - 0.5)

        det = xx * yy - xy * xy
        if det < self.MIN_DET or det < self.MIN_CONDITION_RATIO * xx * yy:
            return False

        self.x_axis = Point((yy * xu - xy * yu) / det, (xx * yu - xy * xu) / det)
        self.y_axis = Point((yy * xv - xy * yv) / det, (xx * yv - xy * xv) / det)

        error = 0.0
        for i in range(9):
            pred = self.predict(self.samples[i])
            t = self.target(i)
            error += math.hypot(pred.x - t.x, pred.y - t.y)
        self.mean_error = error / 9.0
        self.ready = self.mean_error < self.MAX_MEAN_ERROR
        return self.ready


@dataclass(slots=True)
class TargetCapture:
    """Consecutive valid-frame gaze target capture (Controls.hpp TargetCapture)."""

    SETTLE_S: float = 2.0
    HOLD_S: float = 1.5
    TIMEOUT_S: float = 18.0
    FEEDBACK_S: float = 0.65

    start: float = 0.0
    previous: float = 0.0
    elapsed: float = 0.0
    saved: float = 0.0
    count: int = 0
    sum_point: Point = field(default_factory=Point)

    def expired(self, now: float) -> bool:
        return not self.saved and (now - self.start) >= self.TIMEOUT_S

    def progress(self) -> float:
        return min(1.0, self.elapsed / self.HOLD_S)

    def feed(self, point: Point | tuple[float, float], valid: bool, now: float) -> bool:
        if self.saved or self.expired(now) or (now - self.start) < self.SETTLE_S:
            return False
        if not valid:
            self.previous = 0.0
            return False
        if self.previous and now > self.previous and (now - self.previous) < 0.4:
            self.elapsed += now - self.previous
        self.previous = now
        px, py = point.as_tuple() if isinstance(point, Point) else (float(point[0]), float(point[1]))
        self.sum_point.x += px
        self.sum_point.y += py
        self.count += 1
        if self.elapsed < self.HOLD_S or self.count < 8:
            return False
        self.saved = now
        return True

    def average(self) -> Point:
        if self.count == 0:
            return Point(0.0, 0.0)
        return Point(self.sum_point.x / self.count, self.sum_point.y / self.count)


class GazeAccuracy:
    """Independent 5-point gaze validation accuracy tracker (Controls.hpp Accuracy)."""

    TARGETS: tuple[Point, ...] = (
        Point(0.28, 0.28),
        Point(0.74, 0.65),
        Point(0.31, 0.76),
        Point(0.69, 0.22),
        Point(0.52, 0.61),
    )

    def __init__(self) -> None:
        self.distance: float = 0.0
        self.worst: float = 0.0
        self.local_sum: float = 0.0
        self.frames: int = 0
        self.inside: int = 0
        self.completed: int = 0
        self.filtered: Point = Point(0.0, 0.0)

    def sample(self, prediction: Point | tuple[float, float], width: float, height: float) -> None:
        if self.completed >= len(self.TARGETS):
            return
        px, py = prediction.as_tuple() if isinstance(prediction, Point) else (float(prediction[0]), float(prediction[1]))
        if self.frames == 0:
            self.filtered = Point(px, py)
        else:
            self.filtered.x += 0.2 * (px - self.filtered.x)
            self.filtered.y += 0.2 * (py - self.filtered.y)
        t = self.TARGETS[self.completed]
        d = math.hypot((self.filtered.x - t.x) * width, (self.filtered.y - t.y) * height)
        self.local_sum += d
        self.frames += 1

    def finish(self) -> None:
        if self.frames == 0 or self.completed >= len(self.TARGETS):
            return
        err = self.local_sum / self.frames
        self.distance += err
        self.worst = max(self.worst, err)
        if err <= 22.0:
            self.inside += 1
        self.completed += 1
        self.frames = 0
        self.local_sum = 0.0

    def mean(self) -> float:
        return (self.distance / self.completed) if self.completed else 0.0


class GestureBindingTable:
    """Preconfigured + custom per-profile gesture-to-action binding resolver (DATA-driven)."""

    def __init__(
        self,
        defaults: dict[str, dict[str, Any]] | None = None,
        *,
        dwell_seconds: dict[str, float] | None = None,
    ) -> None:
        self._defaults: dict[str, dict[str, Any]] = {}
        self._dwell_seconds: dict[str, float] = {
            Pose.PALM.value: PoseGate.PALM_DWELL_S,
            Pose.MIDDLE_PINCH.value: PoseGate.PINCH_DWELL_S,
        }
        if dwell_seconds:
            for k, v in dwell_seconds.items():
                self._dwell_seconds[str(k)] = float(v)
        for gesture, spec in (defaults or {}).items():
            self._defaults[str(gesture)] = self._normalize_spec(str(gesture), spec, source="default")
        self._profiles: dict[str, dict[str, dict[str, Any] | None]] = {}

    @classmethod
    def load_default(cls, path: str | Path | None = None) -> GestureBindingTable:
        p = Path(path) if path is not None else DEFAULT_BINDINGS_PATH
        raw = json.loads(p.read_text(encoding="utf-8"))
        return cls(
            defaults=raw.get("bindings") or {},
            dwell_seconds=raw.get("dwell_seconds") or {},
        )

    @staticmethod
    def _normalize_spec(
        gesture: str,
        spec: dict[str, Any] | str,
        *,
        source: str,
    ) -> dict[str, Any]:
        if isinstance(spec, str):
            action = spec.strip()
            if not action:
                raise ValueError(f"gesture {gesture!r} action must be non-empty")
            return {
                "gesture": gesture,
                "action": action,
                "description": "",
                "dwell_s": 0.0,
                "params": {},
                "disabled": False,
                "source": source,
            }
        if not isinstance(spec, dict):
            raise ValueError(f"gesture {gesture!r} binding must be a dict, str, or None")
        if spec.get("disabled") is True:
            return {
                "gesture": gesture,
                "action": None,
                "description": str(spec.get("description") or ""),
                "dwell_s": float(spec.get("dwell_s", 0.0)),
                "params": copy.deepcopy(dict(spec.get("params") or {})),
                "disabled": True,
                "source": source,
            }
        action = str(spec.get("action") or "").strip()
        if not action:
            raise ValueError(f"gesture {gesture!r} binding missing non-empty `action`")
        return {
            "gesture": gesture,
            "action": action,
            "description": str(spec.get("description") or ""),
            "dwell_s": float(spec.get("dwell_s", 0.0)),
            "params": copy.deepcopy(dict(spec.get("params") or {})),
            "disabled": False,
            "source": source,
        }

    def register_profile(
        self,
        profile_id: str,
        overrides: dict[str, dict[str, Any] | str | None],
    ) -> dict[str, dict[str, Any]]:
        """Register or update custom gesture overrides for a person/actor profile."""
        pid = str(profile_id).strip()
        if not pid:
            raise ValueError("profile_id must be a non-empty string")
        bucket = self._profiles.setdefault(pid, {})
        for gesture, spec in overrides.items():
            gname = str(gesture).strip()
            if not gname:
                raise ValueError("gesture name must be non-empty")
            if spec is None:
                bucket[gname] = None
            else:
                bucket[gname] = self._normalize_spec(gname, spec, source=f"profile:{pid}")
        return self.list_bindings(profile_id=pid)

    def clear_profile(self, profile_id: str) -> bool:
        return self._profiles.pop(profile_id, None) is not None

    def resolve(self, gesture: str, *, profile_id: str | None = None) -> dict[str, Any] | None:
        """Resolve `gesture` for `profile_id` (falling back to default). Returns None if disabled/unknown."""
        gname = str(gesture).strip()
        if profile_id is not None and profile_id in self._profiles:
            overrides = self._profiles[profile_id]
            if gname in overrides:
                entry = overrides[gname]
                if entry is None or entry.get("disabled"):
                    return None
                return copy.deepcopy(entry)
        default_entry = self._defaults.get(gname)
        if default_entry is None or default_entry.get("disabled"):
            return None
        return copy.deepcopy(default_entry)

    def list_bindings(self, profile_id: str | None = None) -> dict[str, dict[str, Any]]:
        """Return all active gesture bindings for `profile_id`."""
        names = set(self._defaults.keys())
        if profile_id is not None and profile_id in self._profiles:
            names.update(self._profiles[profile_id].keys())
        out: dict[str, dict[str, Any]] = {}
        for gname in sorted(names):
            resolved = self.resolve(gname, profile_id=profile_id)
            if resolved is not None:
                out[gname] = resolved
        return out

    def make_pose_gate(self, profile_id: str | None = None) -> PoseGate:
        """Build a PoseGate honoring default or profile-customized dwell thresholds."""
        dwells = dict(self._dwell_seconds)
        palm_b = self.resolve("palm_hold", profile_id=profile_id)
        if palm_b is not None and palm_b.get("dwell_s", 0.0) > 0.0:
            dwells[Pose.PALM.value] = float(palm_b["dwell_s"])
        pinch_b = self.resolve("middle_pinch_hold", profile_id=profile_id)
        if pinch_b is not None and pinch_b.get("dwell_s", 0.0) > 0.0:
            dwells[Pose.MIDDLE_PINCH.value] = float(pinch_b["dwell_s"])
        return PoseGate(dwell_overrides=dwells)


__all__ = [
    "AffineGazeCalibrator",
    "DEFAULT_BINDINGS_PATH",
    "GPPoint",
    "GazeAccuracy",
    "GestureAction",
    "GestureBindingTable",
    "GestureEvent",
    "PalmNormalizedTracker",
    "Point",
    "Pose",
    "PoseGate",
    "TargetCapture",
    "palm_normalized_gap",
]
