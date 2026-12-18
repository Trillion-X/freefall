# src/freefall/watch/

Live watch (V16 of the voice plan): the words heard, progress speech and a live-watch link for each job.

| File | What it owns |
|---|---|
| `__init__.py` | `Watch`: turns real task updates, heard words and the 60 s silence clock into events; speaks progress only when the switch row is on |
| `store.py` | `Store`: the event log, one JSON line per real event in `<data folder>/watch/events.jsonl`, each with a sequence number |
| `progress.py` | The progress switch row `<data folder>/watch/progress.json`; "stop progress" and "progress on" as whole lines |
| `server.py` | The loopback page server on 127.0.0.1 (`FREEFALL_WATCH_PORT`, default 8797) with `/watch/<job>` and `/watch/<job>.json?after=N` |
| `page.py` | The static live page: current step, steps and checks, words heard; it polls once a second |

Rules this package keeps:

- Only real events are kept or spoken: a job started, a step or check the task store wrote, a job finished, a line heard, or a silence of 60 s (which names the last real event).
- Progress speech is gated by the row on each line, so "stop progress" silences the next event.
- A reconnect re-reads the store first, so an event kept before is never kept or spoken again.
- The session glue is in `src/freefall/server/session.py` only: the import, `Watch(...)` in `__init__`, the `task.updated` hook at the top of `emit`, and the heard-line hook in `listen`.
