# voice-local-server

Speaks Freefall's `say` lines aloud on this Mac, in the voice the agent chose, with a speech model on this computer
(127.0.0.1:8179, Freefall's `speak = "voice-local"`). Every client's `say` is spoken in every mode, dry-run included
(`src/freefall/audio/speak.py`). Freefall works the same without it: the lines are then shown and not spoken.

- `GET /v1/audio/voices` answers `{"voices": [{"id", "name", "engine", "paid", "default"}]}`: the voices offered to agents whose engine runs here, the default first.
- `POST /v1/audio/speech` with `{"input", "voice"?}` answers `audio/wav` (OpenAI request shape; the `X-Voice` header names the voice used).
- `POST /v1/audio/say` with `{"input", "voice"?}` plays the line on this Mac after every line asked before it, then answers `{"voice", "seconds", "took_seconds", "stopped"}`.
- `POST /v1/audio/stop` stops the line playing and drops the lines waiting.
- `GET /v1/audio/speed?path=speech.seat.NAME` answers `{"path", "speed"}`: the speed that path has now. Each seat's speed is its nearest explicit row in `~/.config/freefall/speech-speed.json` (its own, its groups' nearest first, then `speech` for everyone), else its voice row's speed, else 1 (serve.mjs `speedAt`). Any positive speed: no ceiling or floor. A line is made at its natural pace and stretched with the pitch kept (ffmpeg atempo, chained for any factor), never resampled.

Voices are rows, never a list in code. `--rows` is a command that prints a JSON array of
`{id, label, engine, speaker?, reference?, reference_text?, lang_code?, speed?, agents}`; only rows whose `agents` is
`"default"` or `"offered"` are spoken, and exactly one is `"default"` (spoken when a request names no voice). Adding a
voice is adding a row; rows are read again after 5 seconds. A client names its voice by id: an MCP client sets
`FREEFALL_VOICE` in its server's environment; the app names each agent's voice with `voices.set` (`{"agents": {name: voice id}}`, "Freefall" for the planner), which wins over `FREEFALL_VOICE`; config `voice` speaks otherwise.

The speaking is the speech tool's own code: `--speech` is the folder holding `speak.mjs` and `speak.json` of the
generate-speech tool (Kokoro, Ming and their loudness), run with Node 22 or newer. One speech program stays loaded
while lines come and is closed after two idle minutes.

Start: `node serve.mjs --speech <folder holding speak.mjs> --rows "<command printing the rows>" [--port 8179]`. With `--place <tool place record>` instead of `--speech`, the folder is `tools/generate-speech/read-data` of the tree the record names (`{"place": {"at": ...}}`); when the record names another tree the server ends between requests, so the job that keeps it running starts it on the new one.
