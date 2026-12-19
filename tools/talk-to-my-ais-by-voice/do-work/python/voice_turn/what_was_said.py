"""What was said over a span on this computer: Generic CLI bridge for summarizing what was said over a time span.

The answer itself is the tool's span operation (tools/listen-for-a-while, read-data/span-cli.mjs in the tool registry),
run directly on this computer: this module only turns the kept lines into the tool's heard rows, runs the tool and
prints its answer (the kept lines in order, and the gaps no kept line covers). It keeps nothing and reads no database.

Usage: <kept lines as a JSON array on standard input> | python3 -I -m voice_turn.what_was_said [MINUTES]
Each kept line is {"at": ISO time, "text": words, "speaker": label}. The span ends now and starts MINUTES earlier.
The tool's path comes from VOICE_TURN_SPAN_CLI (the registry copy's read-data/span-cli.mjs), never from this source.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from datetime import datetime, timedelta, timezone

LISTENING = "this-computer"


def heard_rows(kept: list[dict]) -> list[dict]:
    """The tool's heard rows for kept lines: a line is a moment (its start and end are the time it was kept)."""
    rows = []
    for line in kept:
        at = datetime.fromisoformat(str(line["at"]).replace("Z", "+00:00")).astimezone(timezone.utc)
        ms = int(at.timestamp() * 1000)
        iso = at.isoformat(timespec="milliseconds").replace("+00:00", "Z")
        rows.append({
            "id": f"heard:{LISTENING}:{ms}",
            "type": "heard",
            "value": {"listening": LISTENING, "start": iso, "end": iso, "text": str(line.get("text", "")),
                      "speaker": str(line.get("speaker") or "person"), "me": line.get("speaker") in (None, "person")},
        })
    return rows


def span_answer(kept: list[dict], minutes: float, now: datetime | None = None) -> dict:
    """Run the tool's span operation over the last `minutes` before `now` and return its answer."""
    cli = os.environ.get("VOICE_TURN_SPAN_CLI")
    if not cli:
        raise SystemExit("VOICE_TURN_SPAN_CLI must name the tool's read-data/span-cli.mjs")
    end = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    start = end - timedelta(minutes=minutes)
    request = {
        "listening": LISTENING,
        "from": start.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "to": end.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "heard": heard_rows(kept),
    }
    done = subprocess.run(["node", cli], input=json.dumps(request), capture_output=True, text=True, timeout=60)
    if done.returncode != 0:
        raise SystemExit(f"span tool failed: {done.stderr.strip()}")
    return json.loads(done.stdout)


def main(argv: list[str]) -> int:
    minutes = float(argv[1]) if len(argv) > 1 else 1.0
    kept = json.load(sys.stdin)
    print(json.dumps(span_answer(kept, minutes), indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
