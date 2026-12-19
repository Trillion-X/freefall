"""Canonical OS screen input, window focus, accessibility, and interrupt monitoring."""

from . import _win32, ax, backend, events, executor, focus, interrupt, keys, mapping, quartz, windows
from ._win32 import OUR_TAG, ensure_dpi_aware
from .ax import AXElement, element_chain, is_trusted, press
from .backend import live_backend, make_input_backend
from .events import SCROLL_PX_PER_LINE, TYPE_CHUNK, HeldState, OSEvent, plan_events, release_all
from .executor import DEFAULT_AGENT, ELEMENT_VERBS, INPUT_VERBS, ExecResult, Executor, type_refusal
from .focus import FrontApp, MacFrontApp, bring_to_front, make_front_app
from .interrupt import ESC_KEYCODE, UserInputMonitor
from .keys import ALIASES, KEY_CODES, MODIFIER_FLAGS, MODIFIERS, flags_for, normalize_key, parse_combo
from .mapping import Mapping
from .quartz import DryRunBackend, QuartzBackend
from .windows import EXTENDED_VKS, TYPE_GAP_S, VK_NAMES, WindowsBackend, normalize_absolute

__all__ = [
    "ALIASES",
    "AXElement",
    "DEFAULT_AGENT",
    "DryRunBackend",
    "ELEMENT_VERBS",
    "ESC_KEYCODE",
    "EXTENDED_VKS",
    "ExecResult",
    "Executor",
    "FrontApp",
    "HeldState",
    "INPUT_VERBS",
    "KEY_CODES",
    "MODIFIERS",
    "MODIFIER_FLAGS",
    "MacFrontApp",
    "Mapping",
    "OSEvent",
    "OUR_TAG",
    "QuartzBackend",
    "SCROLL_PX_PER_LINE",
    "TYPE_CHUNK",
    "TYPE_GAP_S",
    "UserInputMonitor",
    "VK_NAMES",
    "WindowsBackend",
    "_win32",
    "ax",
    "backend",
    "bring_to_front",
    "element_chain",
    "ensure_dpi_aware",
    "events",
    "executor",
    "flags_for",
    "focus",
    "interrupt",
    "interrupt_win",
    "is_trusted",
    "keys",
    "live_backend",
    "make_front_app",
    "make_input_backend",
    "mapping",
    "normalize_absolute",
    "normalize_key",
    "parse_combo",
    "plan_events",
    "press",
    "quartz",
    "release_all",
    "type_refusal",
    "windows",
]
