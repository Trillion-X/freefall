# tools/decide-when-a-person-finished-talking/

Decides when the person has finished talking: the end-of-turn model asked at each quiet point, the held line that the
next words join, and the early transcript started in the pause before a recording ends.

Made here for Freefall's V54 turn-taking move (its src/freefall/audio code for these three jobs moved into this tool).
Nothing here names a Freefall file, a route row or a speech service. The caller gives what the tool needs.

| File | What it is | Caller gives |
|---|---|---|
| `do-work/end_of_turn.py` | `Turn(entry, ask_floor_ms)`: the smart-turn ONNX model run on the last `seconds` of a line (`chance_samples`, `finished_samples`); `log_mel` and the Slaney filterbank; `_cached` reads the Hugging Face cache, never downloads. | the model entry dict (`model`, `file`, `revision`, `rate`, `seconds`, `finished_above`, `ask_after_quiet_ms`), the floor in ms, float32 samples at the model rate |
| `do-work/line_join.py` | `LineJoin(window_s)`: holds a line the model did not call finished, joins the next words to it, reports when the hold is due. No audio clock, no delivery. | seconds of window |
| `do-work/early_transcript.py` | `EarlyTranscriber(stt, rate, db_of=, after_min_db=, ...)`: transcribes once the speaker has been quiet for `pause_ms`; the early text is kept only when nothing but quiet follows. | any object with async `transcribe(pcm, rate)`, a PCM16 to dBFS function, the level for "talking again" |

## Needs

numpy and onnxruntime, for `end_of_turn.py` only.

## Proof

Run once on a recorded line with the cached model: see the Freefall PR that copies this tool (its commands and output
are in that PR's description).
