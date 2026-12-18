"""This Mac's reply rows: keyed playback and attention, kept in data_dir/reply-playback.json.

The rules live in two tools copied into this project's tools/ folder: stream-an-answer-in-keyed-parts
(do-work/keyed-playback.mjs: a part's key is its position; a surface acknowledges only the next key) and
say-which-device-has-attention (do-work/reply-follow.mjs: the device touched last holds attention). This module
only runs them on the rows it keeps, one call per operation.
"""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[3] / "tools"
PLAYBACK_RUNNER = TOOLS / "stream-an-answer-in-keyed-parts" / "do-work" / "keyed-playback.mjs"
ATTENTION_RUNNER = TOOLS / "say-which-device-has-attention" / "do-work" / "reply-follow.mjs"


class ReplyRowsFailed(RuntimeError):
    pass


class ReplyPlayback:
    def __init__(self, rows_path: Path, node: str | None = None, run=subprocess.run):
        self.rows_path = rows_path
        self.node = node or shutil.which("node")
        self.run = run

    @classmethod
    def in_data_dir(cls, data_dir) -> ReplyPlayback | None:
        return cls(Path(data_dir) / "reply-playback.json") if data_dir else None

    def _rows(self) -> dict:
        try:
            return json.loads(self.rows_path.read_text())
        except FileNotFoundError:
            return {}

    def _run(self, runner: Path, body: dict) -> dict:
        if not self.node:
            raise ReplyRowsFailed("reply rows need Node.js (node) on this Mac")
        done = self.run([self.node, str(runner)], input=json.dumps(body), capture_output=True, text=True, timeout=10)
        if done.returncode != 0:
            raise ReplyRowsFailed(done.stderr.strip()[:200])
        return json.loads(done.stdout)

    def _keep(self, rows: dict) -> None:
        self.rows_path.parent.mkdir(parents=True, exist_ok=True)
        self.rows_path.write_text(json.dumps(rows))

    def _playback(self, ops: list[dict]) -> list[dict]:
        rows = self._rows()
        out = self._run(PLAYBACK_RUNNER, {"rows": rows.get("playback"), "ops": ops})
        rows["playback"] = out["rows"]
        self._keep(rows)
        return out["results"]

    def _attention(self, ops: list[dict]) -> list[dict]:
        rows = self._rows()
        out = self._run(ATTENTION_RUNNER, {"rows": {"attention": rows.get("attention"), "outbox": rows.get("outbox")}, "ops": ops})
        rows.update(out["rows"])
        self._keep(rows)
        return out["results"]

    def add_part(self, reply: str, text: str, voice: str = "") -> int:
        return self._playback([{"op": "addPart", "reply": reply, "text": text, "voice": voice}])[0]["key"]

    def next_part(self, reply: str) -> dict | None:
        result = self._playback([{"op": "nextPart", "reply": reply}])[0]
        return result.get("part")

    def ack(self, reply: str, key: int, surface: str) -> dict:
        return self._playback([{"op": "ack", "reply": reply, "key": key, "surface": surface}])[0]

    def touch(self, device: str) -> dict:
        return self._attention([{"op": "touch", "device": device}])[0]

    def holder(self) -> str | None:
        return self._attention([{"op": "holder"}])[0]["holder"]
