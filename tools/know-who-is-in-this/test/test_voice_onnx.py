"""The ONNX voice runner: numpy Kaldi features (read-data/kaldi_fbank.py), the data row that names the runner
(read-data/voice-model.json), and the parity with the torch runner on the same clips (run when both model files are given).

Run: python -m unittest test.test_voice_onnx    (from tools/know-who-is-in-this)
Parity: WESPEAKER_ONNX=/path/voxceleb_resnet34_LM.onnx WESPEAKER_TEST_WAVS=a.wav,b.wav python -m unittest test.test_voice_onnx
"""

import importlib.util
import json
import os
import unittest
from pathlib import Path

import numpy as np

TREE = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("kaldi_fbank", TREE / "read-data" / "kaldi_fbank.py")
kf = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(kf)


def tone(seconds, hz=220.0):
    t = np.arange(int(seconds * 16000)) / 16000.0
    return (0.3 * np.sin(2 * np.pi * hz * t)).astype(np.float64)


class Features(unittest.TestCase):
    def test_one_row_per_10_ms_after_the_first_25_ms(self):
        self.assertEqual(kf.fbank(tone(1.0)).shape, (1 + (16000 - 400) // 160, 80))

    def test_features_are_finite_and_centred_over_time(self):
        f = kf.fbank(tone(2.0))
        self.assertTrue(np.isfinite(f).all())
        self.assertLess(float(np.abs(f.mean(axis=0)).max()), 1e-9)

    def test_silence_is_floored_not_minus_infinity(self):
        self.assertTrue(np.isfinite(kf.fbank(np.zeros(16000))).all())

    def test_shorter_than_one_frame_is_refused(self):
        with self.assertRaises(ValueError):
            kf.fbank(np.zeros(100))

    def test_mel_banks_cover_every_bin_with_a_triangle(self):
        banks = kf.mel_banks()
        self.assertEqual(banks.shape, (80, 256))
        self.assertTrue((banks.max(axis=1) > 0).all())


class DataRow(unittest.TestCase):
    def setUp(self):
        self.row = json.loads((TREE / "read-data" / "voice-model.json").read_text(encoding="utf-8"))

    def test_the_runner_is_named_by_the_row_and_has_its_model_rows(self):
        self.assertIn(self.row["runner"], self.row["rows"])
        onnx = self.row["rows"]["onnx"]
        self.assertEqual(len(onnx["sha256"]), 64)
        self.assertEqual(onnx["licence"], "cc-by-4.0")
        self.assertEqual(onnx["file"], "voxceleb_resnet34_LM.onnx")
        self.assertEqual(len(onnx["revision"]), 40)


@unittest.skipUnless(os.environ.get("WESPEAKER_ONNX") and os.environ.get("WESPEAKER_TEST_WAVS"), "needs the ONNX file and clips")
class Parity(unittest.TestCase):
    def test_onnx_and_torch_embeddings_agree_on_each_clip(self):
        import wave

        import onnxruntime as ort
        from pyannote.audio import Inference, Model
        import torch

        sess = ort.InferenceSession(os.environ["WESPEAKER_ONNX"], providers=["CPUExecutionProvider"])
        model = Inference(Model.from_pretrained("pyannote/wespeaker-voxceleb-resnet34-LM"), window="whole")
        for path in os.environ["WESPEAKER_TEST_WAVS"].split(","):
            with wave.open(path, "rb") as w:
                s = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float32) / 32768.0
            onnx = sess.run(None, {"feats": kf.fbank(s).astype(np.float32)[None]})[0][0].astype(np.float64)
            torched = np.asarray(model({"waveform": torch.from_numpy(s)[None], "sample_rate": 16000}), dtype=np.float64)
            cos = float(onnx @ torched / (np.linalg.norm(onnx) * np.linalg.norm(torched)))
            self.assertGreaterEqual(cos, 0.99, path)


if __name__ == "__main__":
    unittest.main()
