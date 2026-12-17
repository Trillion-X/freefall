"""Tests for the multipart parser and the audio decoder of serve.py (no model is loaded).

Run: python3 -m pytest tools/whisper-local-server/test_serve.py
"""
import importlib.util
import struct
import sys
import types
from pathlib import Path

import numpy as np

# serve.py imports mlx_whisper at the top; a stand-in keeps these tests free of the model.
sys.modules.setdefault("mlx_whisper", types.ModuleType("mlx_whisper"))
spec = importlib.util.spec_from_file_location("serve", Path(__file__).with_name("serve.py"))
serve = importlib.util.module_from_spec(spec)
spec.loader.exec_module(serve)


def wav(samples: int, rate: int = 16000) -> bytes:
    data = struct.pack("<%dh" % samples, *([0] * samples))
    header = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
    return header + b"data" + struct.pack("<I", len(data)) + data


def test_parse_form_reads_file_and_fields():
    body = (
        b'--B\r\nContent-Disposition: form-data; name="model"\r\n\r\nwhisper-1\r\n'
        b'--B\r\nContent-Disposition: form-data; name="language"\r\n\r\nes\r\n'
        b'--B\r\nContent-Disposition: form-data; name="file"; filename="a.wav"\r\nContent-Type: audio/wav\r\n\r\nRAW\r\n'
        b"--B--\r\n"
    )
    form = serve.parse_form("multipart/form-data; boundary=B", body)
    assert form == {"model": b"whisper-1", "language": b"es", "file": b"RAW"}


def test_decode_resamples_to_16k_mono_float():
    samples = serve.decode(wav(8000, rate=8000))
    assert samples.dtype == np.float32
    assert abs(len(samples) - 16000) <= 2
