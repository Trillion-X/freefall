# tools/stream-an-answer-in-keyed-parts/

Keyed parts of one streamed or spoken reply.

- `src/keyed-parts.mjs`, `src/keyed-parts.json`: copied byte for byte from `tools/stream-an-answer-in-keyed-parts` in the Trillion Workshop (read only, not edited). `moved-from.json` names the source commit and the cmp check.
- `src/playback-row.mjs`: keyed playback of one reply. A part's key is its position. A surface takes the next part after the last acknowledged key; a repeat is refused as "already played", a skipped key as "out of order". Moved here from tools/say-which-device-has-attention in this registry (PR #38).
- `do-work/keyed-playback.mjs`: the run. Input `{ "rows"?, "ops": [...] }` on standard input; output `{ "results", "rows" }`. The caller keeps the rows.

Used by: Freefall src/freefall/audio/speak.py (through the copied tool), tools/say-which-device-has-attention (attention rows stay there).
