"""The voice model the voice gate runs: the WeSpeaker ResNet34 embedding as ONNX, read with onnxruntime (which the brain
already ships). Its pin (repository, revision, file, bytes, sha256, licence) is package data, src/freefall/voice-model.json,
a copy of the tool's row (tools/know-who-is-in-this/read-data/voice-model.json). tests/test_voice_model.py fails when the two
differ. It is fetched like the speech models: once, pinned to one revision, each file checked against its hash before it
appears under its name (local_speech.fetch). Nothing is downloaded by the gate itself; `freefall voice-model install` does
the fetch. The row is read when first used, never at import, so a brain without it still starts (the gate is off, logged)."""

from __future__ import annotations

import functools
import json
from importlib.resources import files
from pathlib import Path

from . import local_speech


@functools.cache
def model() -> local_speech.LocalModel:
    row = json.loads(files("freefall").joinpath("voice-model.json").read_text(encoding="utf-8"))["rows"]["onnx"]
    return local_speech.LocalModel(
        folder="wespeaker-resnet34-onnx",
        repo=row["repo"],
        revision=row["revision"],
        files={row["file"]: (row["file"], row["bytes"], row["sha256"])},
        kind="",
        variant="",
    )


def folder() -> Path:
    return local_speech.models_root() / model().folder


def file() -> Path:
    return folder() / next(iter(model().files))


def installed() -> bool:
    return local_speech.present(model(), folder())


def install(progress=lambda _: None, *, http=None) -> Path:
    return local_speech.fetch(model(), folder(), progress, http=http)
