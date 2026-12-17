# whisper-local-server

Local OpenAI-compatible speech-to-text for Freefall's `stt = "whisper-local"` (127.0.0.1:8178).
`POST /v1/audio/transcriptions` with multipart `file`, `model`, optional `language`; answers `{"text": ...}`.
Runs mlx-whisper (`pip install mlx-whisper`, needs ffmpeg on PATH) with `mlx-community/whisper-large-v3-turbo`,
offline from the local Hugging Face cache; set `WHISPER_LOCAL_MODEL` for another mlx-whisper model.
Start: `python3 serve.py [--port 8178]`.
