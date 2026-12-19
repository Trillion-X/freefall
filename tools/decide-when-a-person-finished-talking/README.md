# tools/decide-when-a-person-finished-talking/

Decides when the person has finished talking: the end-of-turn model asked at each quiet point (Smart Turn v3.2 with
deterministic prosodic fallback), the predictive streaming STT adapter (Earlybird-29M), the held line that the next
words join, and the early transcript started in the pause before a recording ends.

Made here for Freefall's V54 turn-taking move (its src/freefall/audio code for these jobs moved into this tool) and
extended with DATA-driven pluggable Smart Turn v3.2 + Earlybird-29M detectors.
Nothing here names a Freefall file, a route row or a speech service. The caller gives what the tool needs.

| File | What it is | Caller gives |
|---|---|---|
| `read-data/turn-detectors.json` | DATA configuration for Smart Turn v3.2 (`pipecat-ai/smart-turn-v3`, BSD-2-Clause, pinned revision + SHA-256 + thresholds + prosodic fallback weights) and Earlybird-29M (`sahilmahendrakar/Earlybird-29M`, MIT, 80 ms chunks, confidence commit threshold). | optional overrides dict or custom `config_path` |
| `do-work/end_of_turn.py` | `Turn(entry, ask_floor_ms, *, detector=None, allow_fallback=False)` & `Turn.from_config(...)`: runs Smart Turn ONNX on the last `seconds` of a line (`chance_samples`, `finished_samples`, `score_samples`); `log_mel` and Slaney filterbank; `_cached` reads the Hugging Face cache, never downloads. | model entry dict (`model`, `file`, `revision`, `rate`, `seconds`, `finished_above`, `ask_after_quiet_ms`), floor in ms, float32 samples at model rate (or pluggable `detector`) |
| `do-work/smart_turn.py` | `SmartTurnScorer`: DATA-driven semantic end-of-turn scorer using Smart Turn v3.2 ONNX when cached, with a deterministic numpy acoustic+prosodic fallback + exact `latency_ms` telemetry (`SmartTurnResult`, `SmartTurnStats`) so offline/CI environments never break. | optional config override dict / `model_path` / `allow_fallback`, float32 samples or PCM16 bytes |
| `do-work/earlybird_stream.py` | `EarlybirdStream`: predictive streaming STT adapter for Earlybird-29M (80 ms / 1280-sample steps at 16 kHz); emits `EarlybirdUpdate` with `(word, confidence)` + `guess`, and early-commits once confidence >= DATA threshold and stable, with clean offline/CI fallback. | float32 samples (`feed`) or PCM16 bytes (`feed_pcm16`), optional `on_commit` / `fallback_transcriber` |
| `do-work/line_join.py` | `LineJoin(window_s)`: holds a line the model did not call finished, joins the next words to it, reports when the hold is due. No audio clock, no delivery. | seconds of window |
| `do-work/early_transcript.py` | `EarlyTranscriber(stt, rate, db_of=, after_min_db=, ..., turn_detector=None, stream_stt=None)`: transcribes once quiet reaches `pause_ms` or `turn_detector` calls finished; can commit high-confidence `stream_stt` transcripts directly without waiting for batch STT; falls back seamlessly when low confidence or superseded. | any object with async `transcribe(pcm, rate)`, PCM16 to dBFS function, level for "talking again", optional `turn_detector` / `stream_stt` |
| `test/test_turn_detectors.py` | Unit + integration tests for existing contracts, DATA config, Smart Turn ONNX/fallback, Earlybird streaming/fallback, and `EarlyTranscriber` hook wiring. | run with `python3 -m unittest discover -s test -v` |

## Needs

- `numpy` (core features, prosodic fallback, and tests).
- `onnxruntime` (optional, for Smart Turn v3.2 ONNX inference; falls back cleanly when absent if `allow_fallback=True`).
- `torch`, `transformers>=5`, `safetensors` (optional, for Earlybird-29M live streaming; falls back cleanly when absent if `allow_fallback=True`).

## Proof

Run the test suite:

```bash
python3 -m unittest discover -s tools/decide-when-a-person-finished-talking/test -v
```
