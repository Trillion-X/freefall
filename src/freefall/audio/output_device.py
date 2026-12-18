"""This Mac's default sound output, read from Core Audio: its transport type, and its latency terms in ms.

The open microphone hears this Mac's own voice only when the sound comes out of a loudspeaker the microphone can hear.
On headphones (Bluetooth, USB) it never does, so the first sound the microphone hears while a line plays is the person,
and the line can stop at that moment (session.py, hearing.json `stop_on_onset`). Off macOS, or when Core Audio does not
answer, the answer is None and nothing stops on loudness alone.

route() also reads the output latency terms, read on every reply (speak.py logs it, V8.1). Latency terms are Core Audio
properties, in frames, divided by the device's nominal rate:
  device      kAudioDevicePropertyLatency          'ltnc', output scope
  safety      kAudioDevicePropertySafetyOffset     'saft', output scope
  io_buffer   kAudioDevicePropertyBufferFrameSize  'fsiz', output scope
  stream      kAudioStreamPropertyLatency          'slat', first output stream ('stm#' on the device)
"""

from __future__ import annotations

import ctypes
import ctypes.util
import struct
import sys

SYSTEM_OBJECT = 1  # kAudioObjectSystemObject
GLOBAL = "glob"
OUTPUT = "outp"

_lib = None


class _Address(ctypes.Structure):
    _fields_ = [("selector", ctypes.c_uint32), ("scope", ctypes.c_uint32), ("element", ctypes.c_uint32)]


def _code(four: str) -> int:
    return struct.unpack(">I", four.encode("ascii"))[0]


def _core_audio():
    global _lib
    if _lib is None:
        _lib = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreAudio"))
    return _lib


def _read(obj: int, selector: str, scope: str, ctype):
    """One scalar property; raises OSError when Core Audio refuses it."""
    addr = _Address(_code(selector), _code(scope), 0)
    size = ctypes.c_uint32(ctypes.sizeof(ctype))
    val = ctype()
    if _core_audio().AudioObjectGetPropertyData(obj, ctypes.byref(addr), 0, None, ctypes.byref(size), ctypes.byref(val)):
        raise OSError(f"CoreAudio {selector} {scope} refused")
    return val.value


def _stream_ids(dev: int) -> list[int]:
    addr = _Address(_code("stm#"), _code(OUTPUT), 0)
    size = ctypes.c_uint32()
    lib = _core_audio()
    if lib.AudioObjectGetPropertyDataSize(dev, ctypes.byref(addr), 0, None, ctypes.byref(size)):
        raise OSError("CoreAudio stream list refused")
    buf = (ctypes.c_uint32 * (size.value // 4))()
    if lib.AudioObjectGetPropertyData(dev, ctypes.byref(addr), 0, None, ctypes.byref(size), buf):
        raise OSError("CoreAudio stream list refused")
    return list(buf)


def route() -> dict | None:
    """The default output now: transport, rate, each latency term in ms, the total of the terms answered, and whether
    every term was answered. None off macOS or when Core Audio does not answer the device."""
    if sys.platform != "darwin":
        return None
    try:
        dev = _read(SYSTEM_OBJECT, "dOut", GLOBAL, ctypes.c_uint32)
        rate = _read(dev, "nsrt", GLOBAL, ctypes.c_double)
        if not rate:
            return None
        tran = _read(dev, "tran", GLOBAL, ctypes.c_uint32)
        frames = {
            "device": _read(dev, "ltnc", OUTPUT, ctypes.c_uint32),
            "safety": _read(dev, "saft", OUTPUT, ctypes.c_uint32),
            "io_buffer": _read(dev, "fsiz", OUTPUT, ctypes.c_uint32),
        }
    except (OSError, AttributeError, TypeError, ValueError):
        return None
    # The stream's own term: Core Audio refused 'slat' on this Mac in the global and output scopes (measured Dec 17 2026
    # 8:14 PM CST). A refused term is None, never a guessed number; the total then says it is incomplete.
    try:
        streams = _stream_ids(dev)
        stream = _read(streams[0], "slat", GLOBAL, ctypes.c_uint32) if streams else None
    except (OSError, AttributeError, TypeError, ValueError):
        stream = None
    terms = {k: round(v / rate * 1000, 2) for k, v in frames.items()}
    terms["stream"] = None if stream is None else round(stream / rate * 1000, 2)
    answered = [v for v in terms.values() if v is not None]
    return {
        "device_id": dev,
        "transport": struct.pack(">I", tran).decode("ascii", "replace"),
        "rate": rate,
        "terms_ms": terms,
        "total_ms": round(sum(answered), 2),
        "complete": len(answered) == len(terms),
    }


def output_transport() -> str | None:
    """The default output device's transport type as its four letters ("blue" Bluetooth, "bltn" built in,
    "usb " USB ...), or None when it cannot be read."""
    info = route()
    return info["transport"] if info else None
