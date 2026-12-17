"""End of turn: the VAD asks the turn model at its quiet points, and the first "finished" ends the line."""

from __future__ import annotations

import array
import math

import pytest

from freefall.audio.vad import EnergyVAD

RATE = 24000
CHUNK = int(RATE * 0.04)


def tone(seconds: float, level: int = 8000) -> bytes:
    n = int(RATE * seconds)
    return array.array("h", (int(level * math.sin(2 * math.pi * 220 * i / RATE)) for i in range(n))).tobytes()


def quiet(seconds: float) -> bytes:
    return b"\0\0" * int(RATE * seconds)


class Asked:
    """A turn model that answers from a list and records the quiet each ask came at."""

    def __init__(self, answers, points=(0, 50, 100)):
        self.answers, self.ask_after_ms, self.asked = list(answers), points, []

    def finished(self, pcm: bytes, rate: int) -> bool:
        self.asked.append(len(pcm))
        return self.answers.pop(0) if self.answers else False


def end_ms(vad: EnergyVAD, pcm: bytes) -> float | None:
    """ms after the speech at which the VAD ended the line, or None."""
    for i in range(0, len(pcm), CHUNK * 2):
        if any(e.kind == "end" for e in vad.feed(pcm[i : i + CHUNK * 2])):
            return (i + CHUNK * 2) / 2 / RATE * 1000
    return None


def test_finished_at_the_first_quiet_point_ends_the_line_there():
    model = Asked([True])
    ended = end_ms(EnergyVAD(rate=RATE, hangover_ms=800, turn=model), quiet(0.2) + tone(1.0) + quiet(1.0))
    assert len(model.asked) == 1
    assert ended is not None and ended - 1200 <= 40  # the first quiet chunk after the speech


def test_never_finished_ends_at_the_hangover_after_one_ask_per_point():
    model = Asked([False, False, False])
    ended = end_ms(EnergyVAD(rate=RATE, hangover_ms=800, turn=model), quiet(0.2) + tone(1.0) + quiet(1.2))
    assert len(model.asked) == 3
    assert ended is not None and 800 <= ended - 1200 <= 840


def test_speech_after_a_pause_asks_the_points_again():
    model = Asked([False, False, True], points=(0, 50))
    vad = EnergyVAD(rate=RATE, hangover_ms=800, turn=model)
    ended = end_ms(vad, quiet(0.2) + tone(0.6) + quiet(0.12) + tone(0.6) + quiet(1.0))
    assert len(model.asked) == 3  # two in the pause, one after the second part
    assert ended is not None and ended - 1520 <= 40


def test_no_turn_model_is_the_hangover_alone():
    ended = end_ms(EnergyVAD(rate=RATE, hangover_ms=800), quiet(0.2) + tone(1.0) + quiet(1.2))
    assert ended is not None and 800 <= ended - 1200 <= 840


def test_a_row_without_a_turn_entry_names_no_model():
    turn = pytest.importorskip("freefall.audio.turn")  # numpy: the local-stt extra
    assert turn.from_row({"answerer": {}}) is None
    assert turn.from_row(None) is None


def test_a_model_not_in_the_cache_says_where_it_looked(tmp_path, monkeypatch):
    pytest.importorskip("onnxruntime")
    turn = pytest.importorskip("freefall.audio.turn")
    monkeypatch.setenv("HF_HUB_CACHE", str(tmp_path))
    entry = {
        "model": "org/model",
        "file": "m.onnx",
        "revision": "abc",
        "rate": 16000,
        "seconds": 8,
        "finished_above": 0.5,
        "ask_after_quiet_ms": [0],
    }
    with pytest.raises(turn.TurnModelMissing, match=str(tmp_path)):
        turn.Turn(entry)


def test_log_mel_has_whispers_shape_and_range():
    np = pytest.importorskip("numpy")
    turn = pytest.importorskip("freefall.audio.turn")
    x = np.sin(2 * np.pi * 440 * np.arange(8 * 16000) / 16000).astype(np.float32)
    feats = turn.log_mel(x, 16000, turn._mel_filters(16000))
    assert feats.shape == (80, 800)
    assert feats.dtype == np.float32
    assert feats.max() - feats.min() <= 2.0 + 1e-6  # clipped to 8 log10 units below the peak, then divided by 4
