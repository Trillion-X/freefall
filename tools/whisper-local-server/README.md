# whisper-local-server

Local OpenAI-compatible speech-to-text for Freefall's `stt = "whisper-local"` (127.0.0.1:8178).
`POST /v1/audio/transcriptions` with multipart `file`, `model`, optional `language`; answers `{"text": ...}`.

The model is not named here: it is the `hearing` entry (`runner`, `model`) of the `answer-a-persons-message` row in the
Workshop's `tools/route-model-calls/src/model-routes.json`, read from the installed tools tree a place record names.
Runners: `parakeet-mlx` (`pip install parakeet-mlx`) and `mlx-whisper` (`pip install mlx-whisper`); both need ffmpeg on
PATH and read the model from the local Hugging Face cache. The row's model was chosen by `scripts/bench_hot_path.py`
(see BENCHMARKS.md, Hot path). When the record names another tree, the server ends between requests so its keeper
starts it on the new one.

Start: `python3 serve.py --place <tool place record> [--port 8178]`.
