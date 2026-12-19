"""Screen capture: continuous, change-gated, downscaled, timestamped frames (the capture-the-screen tool).

Use the modules directly: capture_the_screen.backends (grab one display), capturer (the capture loop),
gate (change gate and JPEG helpers), ring (the frame ring with async waits), displays (display list, cursor),
policy (adaptive resolution, 0-1000 coordinate mapping, click-retry backoff from read-data/capture-policy.json),
ring_buffer (30-60 Hz local changed-frame ring buffer and 1-2 FPS duplex cloud keyframe picker).
"""

from .gate import ChangeGate, diff_score, downscale, encode_jpeg, fit_size
from .policy import (
    ClickRetryPolicy,
    CoordinateMapper,
    NormalizedBox,
    NormalizedPoint,
    ResolutionSpec,
    RetryDecision,
    load_capture_policy,
    select_max_edge,
    select_resolution,
)
from .ring import FrameRing
from .ring_buffer import (
    BufferedFrame,
    ChangeMetrics,
    ChangedFrameRingBuffer,
    measure_change,
)
from .types import Clock, DisplayGeometry, Frame

__all__ = [
    "BufferedFrame",
    "ChangeGate",
    "ChangeMetrics",
    "ChangedFrameRingBuffer",
    "ClickRetryPolicy",
    "Clock",
    "CoordinateMapper",
    "DisplayGeometry",
    "Frame",
    "FrameRing",
    "NormalizedBox",
    "NormalizedPoint",
    "ResolutionSpec",
    "RetryDecision",
    "diff_score",
    "downscale",
    "encode_jpeg",
    "fit_size",
    "load_capture_policy",
    "measure_change",
    "select_max_edge",
    "select_resolution",
]
