# Give each AI a name and a voice

`do-work/seats.py` keeps one seat per AI session: a spoken call-name, a voice, and optional provider metadata, saved atomically in a JSON file the caller names.

A resumed session keeps its seat (including custom renames and provider metadata). A new seat picks an unused favorite from the caller's optional DATA list if provided, else extracts a clean spoken word from an optional hint (rejecting hex IDs, UUIDs, and generic session boilerplate), else synthesizes an unlimited, deterministic, collision-free pronounceable call-name from an open phonetic syllable grammar (zero hardcoded name list, zero finite ceiling). Voices are balanced by least-used count across live seats (preferring matching sex when available) and never exhaust even with thousands of concurrent seats.

Why its own tool and not voice-local-server: the speech server turns text into sound and has no notion of a session or of who an AI is. A seat is identity that persists across sessions and needs only a list of voices handed to it, so putting it in the speech server would make speech own identity. Any favorite names list is the person's own DATA and stays with the caller.
