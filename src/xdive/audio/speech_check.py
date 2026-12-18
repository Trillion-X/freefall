"""Is this short stretch of sound a person speaking: Silero VAD (onnx-community/silero-vad, MIT), run with onnxruntime.

The energy VAD (vad.py) opens on any sound louder than the room: a breath, a chair, a cough. Stopping a line on that cut
the voice off while the person had said nothing (the person, Dec 17 2026 3:13 PM CST: "you just end up stopping, and I
haven't even said anything yet"). So the first `confirm_ms` after an onset are scored by Silero, the model Pipecat,
LiveKit and local-voice use for this, and only speech stops the line (session.py, hearing.json `stop_on_onset`).
The model is the one kept in this Mac's Hugging Face cache; nothing is downloaded. None when it cannot be loaded."""

from __future__ import annotations

import glob
import os
import threading

import numpy as np

_FRAME = 512  # Silero's window at 16 kHz
_CONTEXT = 64
_lock = threading.Lock()
_session = None
_loaded = False


def _model():
    global _session, _loaded
    with _lock:
        if not _loaded:
            _loaded = True
            home = os.environ.get("HF_HOME") or os.path.expanduser("~/.cache/huggingface")
            paths = sorted(glob.glob(os.path.join(home, "hub", "models--onnx-community--silero-vad", "snapshots", "*", "onnx", "model.onnx")))
            if paths:
                try:
                    import onnxruntime as rt

                    _session = rt.InferenceSession(paths[-1], providers=["CPUExecutionProvider"])
                except Exception:
                    _session = None
        return _session


def speech_share(pcm: bytes, rate: int, threshold: float) -> float | None:
    """The share of Silero's 32 ms windows in `pcm` (PCM16 mono at `rate`) that score at least `threshold`, or None
    when the model is not on this Mac."""
    session = _model()
    if session is None or len(pcm) < 4:
        return None
    x = np.frombuffer(pcm[: len(pcm) - len(pcm) % 2], dtype="<i2").astype(np.float32) / 32768.0
    if rate != 16000:
        n = int(len(x) * 16000 / rate)
        x = np.interp(np.linspace(0, len(x) - 1, n), np.arange(len(x)), x).astype(np.float32)
    state = np.zeros((2, 1, 128), np.float32)
    context = np.zeros((1, _CONTEXT), np.float32)
    sr = np.array(16000, dtype=np.int64)
    scores = []
    for i in range(0, len(x) - _FRAME + 1, _FRAME):
        frame = x[i : i + _FRAME].reshape(1, -1)
        out, state = session.run(["output", "stateN"], {"input": np.concatenate([context, frame], 1), "state": state, "sr": sr})
        context = frame[:, -_CONTEXT:]
        scores.append(float(out[0][0]))
    if not scores:
        return None
    return sum(s >= threshold for s in scores) / len(scores)
