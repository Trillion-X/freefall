"""Silent words: a task mouthed with no sound, with AirPods in, read from their head motion.

The copied tool tools/read-silently-mouthed-words-from-headphone-motion (its record row, record-headphone-motion.mjs)
records one take on this Mac and reads it with the person's trained model; this module runs it with node and gives
back the words, or says why there are none. A take is acted on only when the tool marks it accepted (sure enough at
the model's threshold); a take of nothing, or one far from every trained word, is never turned into a task.
Train the model with the same tool (do: train) from takes recorded with label set to the words.
"""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

RECORDER = (
    Path(__file__).resolve().parents[3]
    / "tools"
    / "read-silently-mouthed-words-from-headphone-motion"
    / "do-work"
    / "record-headphone-motion.mjs"
)
# Imports the recorder by its path (argv[1]), hands it the request on stdin, prints its answer as one JSON line.
RUNNER = (
    "import { pathToFileURL } from 'node:url';"
    "import { text } from 'node:stream/consumers';"
    "try { const { recordHeadphoneMotion } = await import(pathToFileURL(process.argv[1]).href);"
    "console.log(JSON.stringify(await recordHeadphoneMotion(JSON.parse(await text(process.stdin))))); }"
    "catch (error) { console.log(JSON.stringify({ error: error.message })); }"
)
SETUP = "npm ci --prefix tools/content-identity"


class SilentWordsFailed(RuntimeError):
    pass


def read_silent_words(model_path: str | Path, seconds: float = 3.0, *, node: str | None = None, run=subprocess.run) -> str:
    """Record one silently mouthed take and answer its words; raise SilentWordsFailed with the reason otherwise."""
    if not RECORDER.exists():
        raise SilentWordsFailed(f"the silent-words tool is not here ({RECORDER}); run Freefall from its checkout")
    node = node or shutil.which("node")
    if not node:
        raise SilentWordsFailed("silent words need Node.js (node) on this Mac")
    try:
        model = json.loads(Path(model_path).read_text())
    except (OSError, ValueError) as exc:
        raise SilentWordsFailed(f"could not read the silent-words model {model_path}: {exc}") from exc
    request = json.dumps({"seconds": seconds, "model": model})
    done = run(
        [node, "--input-type=module", "-e", RUNNER, str(RECORDER)],
        input=request,
        capture_output=True,
        text=True,
        timeout=seconds + 60,
    )
    lines = [line for line in (done.stdout or "").splitlines() if line.strip()]
    if not lines:
        raise SilentWordsFailed(f"the silent-words tool answered nothing: {(done.stderr or '').strip()[-300:]}")
    answer = json.loads(lines[-1])
    if answer.get("error"):
        why = answer["error"]
        if "@noble/hashes" in why:
            why += f" (run once: {SETUP})"
        raise SilentWordsFailed(why)
    reading = answer.get("reading") or {}
    if not reading.get("accepted"):
        heard = reading.get("label") or "nothing"
        raise SilentWordsFailed(
            f"no words sure enough to act on (best match {heard!r} at {reading.get('confidence', 0):.2f})"
        )
    return reading["words"]
