"""Where this Mac's sound goes now: the default output device's transport type, read from Core Audio.

The open microphone hears this Mac's own voice only when the sound comes out of a loudspeaker the microphone can hear.
On headphones (Bluetooth, USB) it never does, so the first sound the microphone hears while a line plays is the person,
and the line can stop at that moment (session.py, hearing.json `stop_on_onset`). Off macOS, or when Core Audio does not
answer, the answer is None and nothing stops on loudness alone."""

from __future__ import annotations

import ctypes
import ctypes.util
import struct
import sys


def _fourcc(s: str) -> int:
    return struct.unpack(">I", s.encode("ascii"))[0]


class _Address(ctypes.Structure):
    _fields_ = [("selector", ctypes.c_uint32), ("scope", ctypes.c_uint32), ("element", ctypes.c_uint32)]


def output_transport() -> str | None:
    """The default output device's transport type as its four letters ("blue" Bluetooth, "bltn" built in,
    "usb " USB ...), or None when it cannot be read."""
    if sys.platform != "darwin":
        return None
    try:
        lib = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreAudio"))
        device, size = ctypes.c_uint32(), ctypes.c_uint32(4)
        addr = _Address(_fourcc("dOut"), _fourcc("glob"), 0)
        if lib.AudioObjectGetPropertyData(1, ctypes.byref(addr), 0, None, ctypes.byref(size), ctypes.byref(device)):
            return None
        kind, size = ctypes.c_uint32(), ctypes.c_uint32(4)
        addr = _Address(_fourcc("tran"), _fourcc("glob"), 0)
        if lib.AudioObjectGetPropertyData(device.value, ctypes.byref(addr), 0, None, ctypes.byref(size), ctypes.byref(kind)):
            return None
        return struct.pack(">I", kind.value).decode("ascii", "replace")
    except (OSError, AttributeError, TypeError):
        return None
