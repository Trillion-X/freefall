# capture-and-play-live-audio

Canonical brand-free Python live audio capture, VAD, STT, speaker verification, and spoken reply playback toolkit.

## Package layout

- `do-work/capture_and_play_live_audio/`
  - `_runtime.py`: host runtime dependency-injection hooks (tools root, DATA loaders, HTTP client, clock, decider, env aliases) with standalone brand-free defaults
  - `sources.py`: mono PCM16 WAV read/write, linear resampling, paced WAV chunks, and live microphone stream
  - `output_device.py`: macOS CoreAudio default output device transport detection
  - `vad.py`, `speech_check.py`: adaptive energy VAD with noise escape, Silero gate, and speech-onset confirmation
  - `utterance.py`: silence check, transcript noise-tag cleaning, and multilingual stop-phrase detection
  - `local_speech.py`, `stt.py`: SHA-256-pinned on-device ONNX speech models and pluggable local/cloud STT adapters
  - `voice.py`: streaming `VoicePipeline` (chunks -> VAD -> partial/final STT -> addressed-to-agent decider)
  - `voice_gate.py`, `voice_model.py`: local speaker-verification gate, enrollment, and WeSpeaker ResNet34 ONNX pin
  - `speak.py`, `reply_playback.py`, `speech_speed.py`, `voice_tool.py`: spoken reply playback, echo suppression, keyed playback/attention state, and speech-speed commands
  - `turn.py`, `turn_tools.py`, `early.py`, `hearing_row.py`, `silent_words.py`: adapters for sibling canonical tools
- `read-data/`: default `hearing.json`, `own-voice.json`, and `voice-model.json` DATA rows
- `test/`: standalone unit tests
