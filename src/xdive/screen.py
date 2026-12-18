"""Glue to the capture-the-screen tool (tools/capture-the-screen, staged from registry).

The capture code is the tool's; this module only puts the tool on the import path and names what xdive
imports, so the brain, the server and the CLI keep one import point. Nothing here captures anything itself.
"""

from . import capture_policy
from . import types as _types  # noqa: F401  (puts the capture tool on sys.path before the imports below)
from .capture_policy import (
    DuplexFrameBridge,
    load_capture_policy,
    make_changed_frame_ring,
    make_click_retry_policy,
    make_coordinate_mapper,
    select_max_edge,
    select_resolution,
)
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
    "DuplexFrameBridge",
    "FrameRing",
    "MSSBackend",
    "SCKBackend",
    "backends",
    "capture_policy",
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
    "load_capture_policy",
    "make_backend",
    "make_changed_frame_ring",
    "make_click_retry_policy",
    "make_coordinate_mapper",
    "pick_display",
    "ring",
    "select_max_edge",
    "select_resolution",
    "shows_after",
]
