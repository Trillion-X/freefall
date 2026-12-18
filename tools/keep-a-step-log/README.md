# Keep a step log

`do-work/step_log.py` keeps one row per act a room runs, in the person's own database table named by
`read-data/step-log.json` (room_steps, created by `migrations/001-room-steps.sql`). The write and read are SQL run through
the held-password psql pattern; nothing is written to disk.

The caller supplies the runner (psql_runner with the held-value reader and the psql helper) so the program has no
path of its own into another tool.
