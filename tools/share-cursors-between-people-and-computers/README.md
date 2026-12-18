# share-cursors-between-people-and-computers

Cursor rows for a person and for the AIs: one row per pointer. A pointer is a fingertip from the Mac camera (`do-work/fingers.py`, MediaPipe gesture landmarks; pinch = click; a pinch over an AI cursor grabs it) or an AI's pointer written by the act path. Each row names its owner (`actor`, `actor_kind`), its source, its computer, its position in top-left screen points, its colour and label, whether it is pinched, its click count and which person's cursor holds it.

## Files

| File | Purpose |
|---|---|
| `do-work/rows.py` | The row store (SQLite, `CURSOR_ROWS_FILE`, else `~/.freefall/cursors.sqlite`): put, read, the newest live person row, and a person holding an AI row. |
| `do-work/fingers.py` | The camera tracker: one row per fingertip, pinch = click, grab. The overlay is passed in by the caller. |
| `do-work/sync.py` | Sender and receiver. One named thing per person per computer (`cursor-rows:<person>:<computer>`), identity `1f:` + BLAKE3 of its bytes, replaced on each change; the receiver refuses bytes that do not hash to the named identity. |
| `do-work/cli.py` | `read`, `target`, `send`, `receive`. |
| `read-data/settings.json` | The gesture model (by its BLAKE3 name), camera, pinch thresholds, and the person label as data (`person.name` null until a person row supplies it, then `name_missing_label`: "you"). |
| `what-this-tool-does-and-how-to-run-it.json` | The five tool rows. |

## Transport: what is built and what is not

- Built: the sender writes the person's rows of this computer as one document; the receiver takes it by identity from a source and keeps the rows as remote rows (`<computer>|<row id>`).
- Source here is a directory. Through the engine the same two calls travel as pinned engine calls. The engine route for a registry tool is the open decision of the person who owns the tools. Until it is decided, the proof runs two processes on one Mac with separate stores and one outbox between them.
- The person's name is not in data: `person.name` stays null. The name belongs in the signed-in person's own row (V26 People enrolment finding, recorded in `read-data/settings.json` `person._finding`).

## Measured

The proof runs are in the scratch clone `.git/scratch/v50/tool-registry` and recorded in the calendar row `record:calendar-task:voice-plan:v50-finger-shared-and-infinite-cursors`.
