# actor-rows-from-ai-sessions

Makes one actor row per recently active AI session on this computer, and provides the unified live actor discovery & two-way steering registry (`do-work/local_actors.py`). No gateway, no network.

- `produce_actor_rows.py`: the CLI producer. Standard library only. Reads each session file's head and tail, never the whole file.
- `sources.json`: the data. Folders, the id, title, cwd, model, provider and last words of each kind of session, and how to resume it. Every AI name, folder and field path lives here.
- `do-work/local_actors.py`: unified live actor registry (`LiveActor`, `LiveActorRegistry`, `ProcessInfo`, `normalize_provider`, `safe_actor_filename`, `sign_steering_envelope`, `verify_steering_envelope`, `discover_socket_actors`, `discover_antigravity_actors`, `discover_t3_threads`, `discover_process_actors`). Deduplicates live socket-present actors, Antigravity transcripts, T3 Code threads, and running CLI harness processes into one unified space with smooth ephemeral dissolve lifecycle and HMAC-SHA256 signed two-way steering across `voice`, `text`, and `gesture` modalities. Standard library only.

Run: `python3 -I produce_actor_rows.py --out ROWS.json` (prints the rows to stdout too).

Row fields: `id`, `name`, `aliases`, `voice`, `route` (`how`, `argv`, `cwd`), `computer`, `working_on` (the session's last assistant text), `last_words_from_person`, `model`, `provider`, `session_id`, `ai`, `last_active_at`.

Intended registry home: `tool-registry/tools/keep-and-wake-ai-sessions-on-this-computer` (its harness rows already name the same session folders). Not yet copied there; the copy is made with `tool:add-a-tool-to-a-project`.
