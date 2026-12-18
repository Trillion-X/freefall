"""The voice model the voice gate runs: the WeSpeaker ResNet34 embedding as ONNX, read with onnxruntime (which the brain
already ships). Its pin (repository, revision, file, bytes, sha256, licence) is the tool's data row
(tools/know-who-is-in-this/read-data/voice-model.json), not a copy here. It is fetched like the speech models: once, pinned to
one revision, each file checked against its hash before it appears under its name (local_speech.fetch). Nothing is downloaded
by the gate itself; `freefall voice-model install` does the fetch.
"""

from __future__ import annotations

import json
from pathlib import Path

from . import local_speech

ROW = Path(__file__).resolve().parents[3] / "tools" / "know-who-is-in-this" / "read-data" / "voice-model.json"


def _model() -> local_speech.LocalModel:
    row = json.loads(ROW.read_text(encoding="utf-8"))["rows"]["onnx"]
    return local_speech.LocalModel(
        folder="wespeaker-resnet34-onnx",
        repo=row["repo"],
        revision=row["revision"],
        files={row["file"]: (row["file"], row["bytes"], row["sha256"])},
        kind="",
        variant="",
    )


MODEL = _model()


def folder() -> Path:
    return local_speech.models_root() / MODEL.folder


def file() -> Path:
    return folder() / next(iter(MODEL.files))


def installed() -> bool:
    return local_speech.present(MODEL, folder())


def install(progress=lambda _: None, *, http=None) -> Path:
    return local_speech.fetch(MODEL, folder(), progress, http=http)
