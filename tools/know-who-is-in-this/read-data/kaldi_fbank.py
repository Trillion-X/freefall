"""Kaldi-style 80-number log-mel filterbank features in numpy: the input the WeSpeaker ResNet34 voice model takes.

The same arithmetic as torchaudio.compliance.kaldi.fbank with the settings pyannote's WeSpeaker model uses (16 kHz, 25 ms
frames, 10 ms shift, 80 mel bins from 20 Hz to Nyquist, Hamming window, 0.97 preemphasis, DC offset removed per frame,
512-point FFT, power spectrum, floor at the float epsilon, no dither), followed by the per-utterance mean removal the
WeSpeaker model applies (pyannote/audio models/embedding/wespeaker compute_fbank). Pure: samples in, features out.

Waveform input is float samples in [-1, 1] (scaled here to the int16 range, as the model expects).
"""

from __future__ import annotations

import numpy as np

RATE = 16000
FRAME_LENGTH = 400  # 25 ms at 16 kHz
FRAME_SHIFT = 160  # 10 ms
PADDED = 512  # the frame padded to a power of two
MEL_BINS = 80
LOW_HZ = 20.0
PREEMPHASIS = 0.97
EPSILON = np.finfo(np.float32).eps  # the floor kaldi takes the log at


def _mel(hz):
    return 1127.0 * np.log(1.0 + hz / 700.0)


def mel_banks() -> np.ndarray:
    """(MEL_BINS, PADDED // 2) triangular weights over the FFT bins, as kaldi's MelBanks builds them."""
    bin_hz = RATE / PADDED
    low, high = _mel(LOW_HZ), _mel(RATE / 2.0)
    delta = (high - low) / (MEL_BINS + 1)
    fft_mel = _mel(bin_hz * np.arange(PADDED // 2))
    banks = np.zeros((MEL_BINS, PADDED // 2))
    for b in range(MEL_BINS):
        left, center, right = low + b * delta, low + (b + 1) * delta, low + (b + 2) * delta
        up = (fft_mel - left) / (center - left)
        down = (right - fft_mel) / (right - center)
        banks[b] = np.maximum(0.0, np.minimum(up, down))
    return banks


_BANKS = mel_banks()
_HAMMING = 0.54 - 0.46 * np.cos(2.0 * np.pi * np.arange(FRAME_LENGTH) / (FRAME_LENGTH - 1))


def fbank(samples: np.ndarray) -> np.ndarray:
    """(frames, 80) log-mel features of float samples in [-1, 1], centred over time (WeSpeaker's input)."""
    wave = np.asarray(samples, dtype=np.float64) * (1 << 15)
    if len(wave) < FRAME_LENGTH:
        raise ValueError("A voice needs at least one 25 ms frame.")
    frames = 1 + (len(wave) - FRAME_LENGTH) // FRAME_SHIFT
    index = np.arange(FRAME_LENGTH)[None, :] + FRAME_SHIFT * np.arange(frames)[:, None]
    x = wave[index]
    x = x - x.mean(axis=1, keepdims=True)
    shifted = np.concatenate([x[:, :1], x[:, :-1]], axis=1)
    x = (x - PREEMPHASIS * shifted) * _HAMMING
    spectrum = np.fft.rfft(x, n=PADDED, axis=1)[:, : PADDED // 2]
    power = spectrum.real**2 + spectrum.imag**2
    # einsum, not matmul: the BLAS matmul reports a false divide-by-zero on the exact zeros of a power spectrum
    energy = np.maximum(np.einsum("ij,kj->ik", power, _BANKS), EPSILON)
    features = np.log(energy)
    return features - features.mean(axis=0, keepdims=True)
