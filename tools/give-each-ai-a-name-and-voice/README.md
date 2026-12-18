# Give each AI a name and a voice

`do-work/seats.py` keeps one seat per AI session: a person-style name and a voice, saved in a JSON file the caller names.
A resumed session keeps its seat; a new one takes the next free name and a voice of the same sex that no live seat holds.

Why its own tool and not voice-local-server: the speech server turns text into sound and has no notion of a session or of
who an AI is. A seat is identity that persists across sessions and needs only a list of voices handed to it, so putting it
in the speech server would make speech own identity. The names list is the person's own data and stays with the caller.
