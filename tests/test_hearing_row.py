"""The hearing model comes from the answer route row (audio/hearing_row.py). Nothing here downloads a model."""

import asyncio
import json
from pathlib import Path

import pytest

from freefall.audio import hearing_row
from freefall.audio.hearing_row import HearingError, HearingTranscription, _to_16k, entries, problem


CACHE = Path.home() / ".cache/huggingface/hub/models--mlx-community--parakeet-tdt-0.6b-v3"


def _routes(path: Path, hearing=None) -> str:
    row = {"turn": {"model": "x"}}
    if hearing is not None:
        row["hearing"] = hearing
    path.write_text(json.dumps({"answer-a-persons-message": row}), encoding="utf-8")
    return str(path)


def test_the_row_names_the_model_and_refuses_a_row_without_one(tmp_path):
    with pytest.raises(HearingError, match="hearing list"):
        entries(_routes(tmp_path / "routes.json"))


def test_the_row_entries_are_read_in_order_with_runner_model_and_revision(tmp_path):
    h = {"runner": "parakeet-mlx", "model": "mlx-community/parakeet-tdt-0.6b-v3", "revision": "abc"}
    assert entries(_routes(tmp_path / "routes.json", [h])) == [h]


def test_a_cache_at_another_revision_is_refused(tmp_path, monkeypatch):
    refs = tmp_path / "hub" / "models--mlx-community--parakeet-tdt-0.6b-v3" / "refs"
    refs.mkdir(parents=True)
    (refs / "main").write_text("0000", encoding="utf-8")
    monkeypatch.setenv("HF_HUB_CACHE", str(tmp_path / "hub"))
    h = {"model": "mlx-community/parakeet-tdt-0.6b-v3", "revision": "ed2b7e8c"}
    assert "is not revision" in problem(h)


def test_the_resample_gives_16k_samples():
    assert len(_to_16k(b"\x00\x00" * 480, 24000)) == 320


def test_a_short_utterance_is_empty_without_the_model(tmp_path, monkeypatch):
    path = _routes(tmp_path / "routes.json", {"runner": "parakeet-mlx", "model": "m/x", "revision": "r"})
    monkeypatch.setattr(hearing_row, "problem", lambda h: None)

    def no_model(h, samples):
        raise AssertionError("the model must not run for a short utterance")

    monkeypatch.setattr(hearing_row, "_parakeet_mlx", no_model)
    assert asyncio.run(HearingTranscription(path).transcribe(b"\x00\x00" * 800, 24000)) == ""


@pytest.mark.skipif(not CACHE.exists(), reason="the row's model is not cached on this Mac")
def test_real_model_on_this_mac_measures_a_line(tmp_path):
    h = {
        "runner": "parakeet-mlx",
        "model": "mlx-community/parakeet-tdt-0.6b-v3",
        "revision": "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15",
        "files": {
            "config.json": {"bytes": 244093, "sha256": "f320f1292511f34ec47f513755fe20fd01dbfc09a925d42730e66059a6e1ef4c"},
            "model.safetensors": {"bytes": 2508288736, "sha256": "05e01c7f396c298cf7d23f61da7b504adeab698f0aaeafd9c82d198625464592"},
        },
    }
    stt = HearingTranscription(_routes(tmp_path / "routes.json", h))
    assert stt._why == [None], stt._why
    asyncio.run(stt.warm())
    text = asyncio.run(stt.transcribe(b"\x00\x00" * 16000, 16000))
    assert isinstance(text, str)
    print(f"hearing last_ms={stt.last_ms:.1f}")
