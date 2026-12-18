"""The voice model: its pin is the tool's data row, it is fetched like the speech models (hash-checked, never half-written),
and the voice gate is off, with the command in its log line, until the file is installed."""

import json

import httpx
import pytest

from freefall.audio import local_speech, voice_model
from freefall.audio import voice_gate


def test_the_pin_is_the_tools_data_row(monkeypatch):
    row = json.loads(voice_model.ROW.read_text(encoding="utf-8"))["rows"]["onnx"]
    assert voice_model.MODEL.revision == row["revision"] and len(row["revision"]) == 40
    ((name, (remote, size, sha)),) = voice_model.MODEL.files.items()
    assert (name, remote, size, sha) == (row["file"], row["file"], row["bytes"], row["sha256"])
    assert len(sha) == 64 and size == 26530309
    assert row["licence"] == "cc-by-4.0"


def test_not_installed_until_the_file_is_there(tmp_path, monkeypatch):
    monkeypatch.setenv("FREEFALL_MODELS_DIR", str(tmp_path))
    assert not voice_model.installed()
    assert voice_model.folder() == tmp_path / voice_model.MODEL.folder


def test_a_download_with_the_wrong_hash_is_refused_and_nothing_appears(tmp_path):
    payload = b"not the model"
    model = local_speech.LocalModel(
        "tiny-voice", "org/tiny", "a" * 40, {"m.onnx": ("m.onnx", len(payload), "0" * 64)}, "", ""
    )
    client = httpx.Client(transport=httpx.MockTransport(lambda request: httpx.Response(200, content=payload)))
    with pytest.raises(local_speech.LocalSpeechError, match="not the expected one"):
        local_speech.fetch(model, tmp_path / "tiny", http=client)
    assert not (tmp_path / "tiny" / "m.onnx").exists()
    assert not local_speech.present(model, tmp_path / "tiny")


def test_the_gate_is_off_and_says_the_command_while_the_model_is_missing(tmp_path, monkeypatch):
    import json as _json

    monkeypatch.setenv("FREEFALL_MODELS_DIR", str(tmp_path))
    prints = tmp_path / "voice-print.json"
    prints.write_text(_json.dumps({"me": {"person": "me", "me": True, "samples": [[1.0, 0.0]]}}), encoding="utf-8")
    monkeypatch.setattr(voice_gate, "PRINTS", prints)
    lines = []
    gate = voice_gate.VoiceGate(lines.append)
    assert gate.start(b"\x00\x00" * 2400) is None
    assert len(lines) == 1 and "freefall voice-model install" in lines[0]
