"""The actor rows: each AI the person talks to, by name, and the voice it speaks in.

An actor row is {"id", "name", "aliases"?, "voice", "working_on"?, ...}; `voice` is the id of a voice row of the
voice server (GET /v1/audio/voices), or null for the server's default. The row is the one place an actor's voice
is kept: the brain speaks an actor's `say` lines in it and the app shows and changes it there.

Where the rows live is a setting. `actor_rows` is a command that prints them as a JSON array and
`actor_voice_set` a command that reads {"name", "voice"} on stdin and keeps that voice on that actor's row, so the
rows can live in any store. With neither set they are the file actors.json in the brain's data folder.
"""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

FILE_NAME = "actors.json"
COMMAND_TIMEOUT_S = 10


def _row(raw) -> dict | None:
    """`raw` as an actor row, or None when it is not one (no name, or a field of the wrong type)."""
    if not isinstance(raw, dict):
        return None
    name, voice, aliases = raw.get("name"), raw.get("voice"), raw.get("aliases", [])
    if not (isinstance(name, str) and name.strip()):
        return None
    if voice is not None and not (isinstance(voice, str) and voice):
        return None
    if not (isinstance(aliases, list) and all(isinstance(a, str) and a.strip() for a in aliases)):
        return None
    return dict(raw, id=str(raw.get("id") or name), voice=voice, aliases=aliases)


def voices(rows: list[dict]) -> dict[str, str]:
    """{name or alias -> voice} for every row that names a voice."""
    out: dict[str, str] = {}
    for row in rows:
        if row.get("voice"):
            for name in [row["name"], *row.get("aliases", [])]:
                out[name] = row["voice"]
    return out


def shown(row: dict) -> dict:
    """The row as the app's Actor (protocol actors.updated)."""
    working_on = row.get("working_on")
    return {
        "id": row["id"],
        "name": row["name"],
        "voice": row.get("voice"),
        "working_on": working_on if isinstance(working_on, str) else None,
        "speaking": row.get("speaking") is True,
    }


def _run(command: str, stdin: str | None = None) -> str:
    try:
        done = subprocess.run(
            command,
            shell=True,
            input=stdin,
            capture_output=True,
            text=True,
            timeout=COMMAND_TIMEOUT_S,
            check=True,
        )
    except subprocess.CalledProcessError as exc:
        first = (exc.stderr or "").strip().splitlines()
        raise ValueError(f"{command.split()[0]} failed: {first[0] if first else f'exit {exc.returncode}'}") from exc
    except subprocess.TimeoutExpired as exc:
        raise ValueError(f"{command.split()[0]} took over {COMMAND_TIMEOUT_S} s") from exc
    return done.stdout


class ActorRows:
    def __init__(self, read_command: str = "", write_command: str = "", path: str | Path = ""):
        if bool(read_command) != bool(write_command):
            raise ValueError("actor_rows and actor_voice_set are set together, or neither")
        self.read_command = read_command
        self.write_command = write_command
        self.path = Path(path).expanduser()

    @classmethod
    def from_config(cls, cfg) -> ActorRows:
        return cls(cfg.actor_rows, cfg.actor_voice_set, Path(cfg.data_dir).expanduser() / FILE_NAME)

    def rows(self) -> list[dict]:
        """Every actor row there is now; a row that is not one is left out."""
        if self.read_command:
            text = _run(self.read_command)
        else:
            try:
                text = self.path.read_text(encoding="utf-8")
            except FileNotFoundError:
                return []
        try:
            raw = json.loads(text)
        except json.JSONDecodeError as exc:
            raise ValueError(f"the actor rows are not JSON: {exc}") from exc
        if not isinstance(raw, list):
            raise ValueError("the actor rows are not a JSON array")
        return [row for row in map(_row, raw) if row is not None]

    def set_voice(self, name: str, voice: str | None) -> None:
        """Keep `voice` (None: the server's default) on the row named `name`."""
        if self.write_command:
            _run(self.write_command, json.dumps({"name": name, "voice": voice}))
            return
        rows = self.rows()
        row = next((r for r in rows if r["name"] == name or name in r["aliases"]), None)
        if row is None:
            rows.append({"id": name, "name": name, "aliases": [], "voice": voice})
        else:
            row["voice"] = voice
        self._write(rows)

    def _write(self, rows: list[dict]) -> None:
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=self.path.parent, prefix=self.path.name + ".", suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:  # mkstemp makes it 0600
                json.dump(rows, fh, indent=2)
            os.replace(tmp, self.path)
        except BaseException:
            Path(tmp).unlink(missing_ok=True)
            raise
