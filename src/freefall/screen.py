"""Glue to the capture-the-screen tool (tools/capture-the-screen, copied into this project).

The capture code is the tool's; this module only puts the tool on the import path and names what Freefall
imports, so the brain, the server and the CLI keep one import point. Nothing here captures anything itself.
"""

from . import types as _types  # noqa: F401  (puts the capture tool on sys.path before the imports below)
from capture_the_screen import backends, capturer, displays, gate, ring
from capture_the_screen.backends import CaptureError, MSSBackend, SCKBackend, make_backend
from capture_the_screen.capturer import Capturer
from capture_the_screen.displays import cursor_position, display_at, list_displays, pick_display
from capture_the_screen.gate import ChangeGate, diff_score, downscale, encode_jpeg, fit_size
from capture_the_screen.ring import META_GRACE_S, FrameRing, shows_after

__all__ = [
    "META_GRACE_S",
    "CaptureError",
    "Capturer",
    "ChangeGate",
    "FrameRing",
    "MSSBackend",
    "SCKBackend",
    "backends",
    "capturer",
    "cursor_position",
    "display_at",
    "diff_score",
    "displays",
    "downscale",
    "encode_jpeg",
    "fit_size",
    "gate",
    "list_displays",
    "make_backend",
    "pick_display",
    "ring",
    "shows_after",
]
