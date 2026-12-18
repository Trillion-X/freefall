# actor-rows-from-ai-sessions

Makes one actor row per recently active AI session on this computer. No gateway, no network.

- `produce_actor_rows.py`: the program. Standard library only. Reads each session file's head and tail, never the whole file.
- `sources.json`: the data. Folders, the id, title, cwd, model, provider and last words of each kind of session, and how to resume it. Every AI name, folder and field path lives here.

Run: `python3 -I produce_actor_rows.py --out ROWS.json` (prints the rows to stdout too).

Row fields: `id`, `name`, `aliases`, `voice`, `route` (`how`, `argv`, `cwd`), `computer`, `working_on` (the session's last assistant text), `last_words_from_person`, `model`, `provider`, `session_id`, `ai`, `last_active_at`.

Intended registry home: `tool-registry/tools/keep-and-wake-ai-sessions-on-this-computer` (its harness rows already name the same session folders). Not yet copied there; the copy is made with `tool:add-a-tool-to-a-project`.
