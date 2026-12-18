"""Screen capture: continuous, change-gated, downscaled, timestamped frames (the capture-the-screen tool).

Use the modules directly: capture_the_screen.backends (grab one display), capturer (the capture loop),
gate (change gate and JPEG helpers), ring (the frame ring with async waits), displays (display list, cursor).
"""

from .gate import ChangeGate, diff_score, downscale, encode_jpeg, fit_size
from .ring import FrameRing
from .types import Clock, DisplayGeometry, Frame

__all__ = [
    "ChangeGate",
    "Clock",
    "DisplayGeometry",
    "Frame",
    "FrameRing",
    "diff_score",
    "downscale",
    "encode_jpeg",
    "fit_size",
]
