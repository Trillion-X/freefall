"""This Mac's reply rows: keyed playback and attention, kept in data_dir/reply-playback.json.

The rules live in two tools copied into this project's tools/ folder: stream-an-answer-in-keyed-parts
(do-work/keyed-playback.mjs: a part's key is its position; a surface acknowledges only the next key) and
say-which-device-has-attention (do-work/reply-follow.mjs: the device touched last holds attention). This module
only runs them on the rows it keeps, one call per operation.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

from . import _runtime

PLAYBACK_RUNNER = _runtime.tools_root() / "stream-an-answer-in-keyed-parts" / "do-work" / "keyed-playback.mjs"
ATTENTION_RUNNER = _runtime.tools_root() / "say-which-device-has-attention" / "do-work" / "reply-follow.mjs"
DEFAULT_TIMEOUT_S = 1.5
_NODE_SEARCH_PATHS = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"),
)


def _find_node() -> str | None:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_NODE_SEARCH_PATHS])
    return shutil.which("node", path=path)


class ReplyRowsFailed(RuntimeError):
    pass


def _local_attention_ops(rows: dict, ops: list[dict]) -> tuple[dict, list[dict]]:
    """Graceful local fallback matching tools/say-which-device-has-attention/src/attention-row.mjs."""
    attention = rows.get("attention")
    if not isinstance(attention, dict):
        attention = {"seq": 0, "holder": None, "touches": []}
    else:
        attention = {
            "seq": int(attention.get("seq") or 0),
            "holder": attention.get("holder"),
            "touches": list(attention.get("touches") or []),
        }
    outbox = rows.get("outbox")
    if not isinstance(outbox, dict):
        outbox = {"items": []}

    results: list[dict] = []
    for step in ops:
        op = step.get("op")
        if op == "touch":
            device = step.get("device")
            attention["seq"] += 1
            attention["holder"] = device
            attention["touches"].append({"seq": attention["seq"], "device": device})
            results.append({"ok": True, "seq": attention["seq"], "holder": device})
        elif op == "holder":
            results.append({"ok": True, "seq": attention["seq"], "holder": attention["holder"]})
        elif op == "keep":
            items = list(outbox.get("items") or [])
            items.append({"text": step.get("text", "")})
            outbox["items"] = items
            results.append({"ok": True, "count": len(items)})
        elif op == "deliverOnWake":
            items = list(outbox.get("items") or [])
            outbox["items"] = []
            results.append({"ok": True, "items": items})
        else:
            results.append({"ok": False, "reason": f"unknown op {op}"})
    return {"attention": attention, "outbox": outbox}, results


def _local_playback_ops(playback: dict | None, ops: list[dict]) -> tuple[dict, list[dict]]:
    """Graceful local fallback matching tools/stream-an-answer-in-keyed-parts/src/playback-row.mjs."""
    row = {"replies": dict(playback.get("replies") or {})} if isinstance(playback, dict) else {"replies": {}}
    results: list[dict] = []
    for step in ops:
        op = step.get("op")
        reply_id = step.get("reply")
        if op == "addPart":
            entry = dict(row["replies"].get(reply_id) or {"parts": [], "acked": -1, "by": []})
            parts = list(entry.get("parts") or [])
            key = len(parts)
            parts.append({"key": key, "text": step.get("text", ""), "voice": step.get("voice", "")})
            entry["parts"] = parts
            row["replies"][reply_id] = entry
            results.append({"ok": True, "key": key})
        elif op == "nextPart":
            entry = row["replies"].get(reply_id)
            if not entry:
                results.append({"ok": False, "reason": "no such reply"})
            else:
                acked = int(entry.get("acked", -1))
                parts = entry.get("parts") or []
                nxt = parts[acked + 1] if 0 <= acked + 1 < len(parts) else None
                results.append({"ok": True, "acked": acked, "part": nxt})
        elif op == "ack":
            entry = row["replies"].get(reply_id)
            key = int(step.get("key", -1))
            surface = step.get("surface", "")
            if not entry:
                results.append({"ok": False, "reason": "no such reply"})
            else:
                parts = list(entry.get("parts") or [])
                acked = int(entry.get("acked", -1))
                if not (0 <= key < len(parts)):
                    results.append({"ok": False, "reason": "no such part", "key": key})
                elif key <= acked:
                    results.append({"ok": False, "reason": "already played", "key": key, "acked": acked})
                elif key != acked + 1:
                    results.append({"ok": False, "reason": "out of order", "key": key, "acked": acked})
                else:
                    by = list(entry.get("by") or [])
                    by.append({"key": key, "surface": surface})
                    row["replies"][reply_id] = {"parts": parts, "acked": key, "by": by}
                    results.append({"ok": True, "key": key, "acked": key})
        else:
            results.append({"ok": False, "reason": f"unknown op {op}"})
    return row, results


class ReplyPlayback:
    def __init__(
        self,
        rows_path: Path,
        node: str | None = None,
        run=subprocess.run,
        *,
        timeout_s: float = DEFAULT_TIMEOUT_S,
    ):
        self.rows_path = rows_path
        self.node = node or _find_node()
        self.run = run
        self.timeout_s = max(0.1, float(timeout_s))
        self._fallback_warned = False

    @classmethod
    def in_data_dir(cls, data_dir) -> ReplyPlayback | None:
        return cls(Path(data_dir) / "reply-playback.json") if data_dir else None

    def _rows(self) -> dict:
        try:
            raw = json.loads(self.rows_path.read_text(encoding="utf-8"))
            return raw if isinstance(raw, dict) else {}
        except (FileNotFoundError, json.JSONDecodeError, OSError):
            return {}

    def _warn_fallback_once(self, runner: Path, exc: Exception) -> None:
        if not self._fallback_warned:
            self._fallback_warned = True
            print(
                f"{_runtime.get('log_prefix')} reply rows runner {runner.name} fell back locally ({type(exc).__name__}: {exc})",
                file=sys.stderr,
                flush=True,
            )

    def _run(self, runner: Path, body: dict) -> dict:
        if not self.node:
            raise ReplyRowsFailed("reply rows need Node.js (node) on this Mac")
        try:
            done = self.run(
                [self.node, str(runner)],
                input=json.dumps(body),
                capture_output=True,
                text=True,
                timeout=self.timeout_s,
            )
        except subprocess.TimeoutExpired as exc:
            raise ReplyRowsFailed(f"{runner.name} timed out after {self.timeout_s:.1f}s") from exc
        except OSError as exc:
            raise ReplyRowsFailed(f"{runner.name} failed to start: {exc}") from exc
        if done.returncode != 0:
            raise ReplyRowsFailed((done.stderr or "").strip()[:200] or f"{runner.name} exited {done.returncode}")
        try:
            return json.loads(done.stdout)
        except json.JSONDecodeError as exc:
            raise ReplyRowsFailed(f"{runner.name} returned invalid JSON") from exc

    def _keep(self, rows: dict) -> None:
        self.rows_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.rows_path.with_suffix(self.rows_path.suffix + ".tmp")
        tmp.write_text(json.dumps(rows), encoding="utf-8")
        os.replace(tmp, self.rows_path)

    def _playback(self, ops: list[dict]) -> list[dict]:
        rows = self._rows()
        try:
            out = self._run(PLAYBACK_RUNNER, {"rows": rows.get("playback"), "ops": ops})
            rows["playback"] = out["rows"]
            results = out["results"]
        except ReplyRowsFailed as exc:
            self._warn_fallback_once(PLAYBACK_RUNNER, exc)
            rows["playback"], results = _local_playback_ops(rows.get("playback"), ops)
        self._keep(rows)
        return results

    def _attention(self, ops: list[dict]) -> list[dict]:
        rows = self._rows()
        try:
            out = self._run(
                ATTENTION_RUNNER,
                {"rows": {"attention": rows.get("attention"), "outbox": rows.get("outbox")}, "ops": ops},
            )
            rows.update(out["rows"])
            results = out["results"]
        except ReplyRowsFailed as exc:
            self._warn_fallback_once(ATTENTION_RUNNER, exc)
            updated, results = _local_attention_ops(rows, ops)
            rows.update(updated)
        self._keep(rows)
        return results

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
