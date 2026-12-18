"""Freefall's enrolment glue (voice-plan V15).

Calls the copied tool `tools/know-who-is-in-this` (tool:capture-an-enrolment-sample), which captures one live voice clip
or face still, enrols it with consent, and removes the capture. This module only starts that tool on this computer,
hands it the request as JSON and returns its answer. It keeps no sound, no picture and no print numbers.
"""

import json
import os
import subprocess
import sys

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
TOOL_DIR = os.path.join(REPO_ROOT, "tools", "know-who-is-in-this")
TIMEOUT_SECONDS = 240


class Refused(RuntimeError):
    """The tool refused the request (no consent, bad length, nothing found) or is not copied here."""


def enrol_sample(request, tool_dir=TOOL_DIR):
    script = os.path.join(tool_dir, "do-work", "capture-an-enrolment-sample.py")
    if not os.path.isfile(script):
        raise Refused(f"The know-who-is-in-this tool is not copied here ({script} is missing).")
    if not str(request.get("consent") or "").strip():
        raise Refused("Consent words are needed before anything is captured.")
    done = subprocess.run([sys.executable, "-I", script], input=json.dumps(request), capture_output=True, text=True,
                          timeout=TIMEOUT_SECONDS)
    lines = [line for line in done.stdout.splitlines() if line.strip()]
    answer = json.loads(lines[-1]) if lines and lines[-1].startswith("{") else {}
    if done.returncode != 0 or "error" in answer:
        raise Refused(answer.get("error") or done.stderr.strip() or "The sample could not be enrolled.")
    return answer
