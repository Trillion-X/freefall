# V32 proofs: what the person says at the Mac

Run from the repo root: `sh scripts/proofs/v32-proofs.sh <id>`. The live proofs (g1 to g4, u1) print a marker, then wait
up to 180 s (`V32_WAIT_S`) for the brain's rows. Read each block's sentences in order.

Source of each sentence: "his words" = quoted from the V32 section of the plan or a message he wrote (plan line numbers
given). "proposed" = written for this proof and NOT yet his words; confirm them with him before the run.

## P1 one line to a named AI while the other AIs keep working
- Sentence (proposed): "Ada, what time is it?"
- Run: `p1` (fixture actors, no person needed).
- Shows: one answer row for Ada with its ms, read while the three task rows are still running; then three task rows answered.
- Live version: not possible yet. The brain never calls the fan-out (`src/freefall/server/fan_out.py` has no caller).

## P2 two conversations at once
- Sentences (proposed): "Ada, SLOW hello from chat A" and "Bo, SLOW hello from chat B", at the same time.
- Run: `p2` (fixture actors, no person needed).
- Shows: two answer rows, one per chat, both answered together in about 6 s.

## P3 a hand-out to every live AI
- Sentence (proposed): "Every AI, check in."
- Run: `p3` (fixture actors, no person needed). Dee has no route on this Mac, so it gets no task.
- Shows: three task rows, one per live AI, and a four-task hand-out refused with nothing written.

## P4 milliseconds per actor
- Sentence (proposed): "Ada, Bo, Cy, SLOW check."
- Run: `p4` (fixture actors, no person needed).
- Shows: one answer row per actor, each with its own ms number.

## G1 talk over the reply three times in a row (his words: "it failed ... after two or three talk-overs", plan V32, CC:2611, R126)
- Ask, and let a reply play: "Tell me about the weather."
- Talk over it three times in a row, each time with a new line. Proposed: "Stop, wait." then "No, the other one." then "Okay, go on."
- Shows: three talk-over log lines, three of his lines kept, and each reply stopped as he began.

## G2 "Sing happy birthday, then I cut you off" (his words: "sing happy birthday as our test", plan V32, CC:2857, R130)
- Say: "Sing happy birthday as our test."
- When the song is under way, cut in with any line. Proposed: "Stop."
- Shows: a talk-over log line, and the song stopping at his cut-in. The script cannot hear the song: ask him "did the song stop when you cut in?" and rerun with `PERSON_HEARD=yes` or `PERSON_HEARD=no`. Without it the script prints PENDING.

## G3 words said during a barge-in are kept (words lost during the barge-in: plan V32, CC:2360 and CC:2404, R116 and R119)
- Ask, and let a reply play: "Tell me about the weather."
- Cut in and say (proposed): "the blue cup is on the left"
- Shows: a person row holding "the blue cup is on the left" in today's conversation file. `V32_BARGE_WORDS` changes the words.

## G4 a spoken stop stops it (his words: "Okay, that's stop now", plan V32, CC:3578, R137)
- Ask, and let a reply play: "Tell me about the weather."
- Say: "Okay, that's stop now"
- Shows: the person row and the brain's own stop test on it. The current `is_stop` (src/freefall/audio/utterance.py) returns False for this sentence (run 23:47 CST Dec 17 2026 on this clone), so the script prints FAIL until the stop phrases in src/freefall/hearing.json accept it.

## U1 type a message in the app's UI and read the reply row back (his words: "make sure yall test it in the ui to make sure that he send message works and u receive it", plan V32 coverage C04)
- Type into the app's message box and send (proposed): "V32 typed check"
- Shows: a person row with "V32 typed check", then a reply row (speaker ai) after it in today's conversation file. `V32_TYPED_WORDS` changes the words.
