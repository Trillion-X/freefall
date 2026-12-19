"""Speaking speed by spoken command, canonical adapter.

The grammar (words to a command) and the speed rows' writer are the voice-local-server tool's do-work/speech_speed.py and
do-work/speak_client.py (copied from the tool registry); the rule itself is the server's speedAt. This module only:
names the seats (their names file), names the seat whose voice a reply is said in, loads the tool's functions, and
says the reply. Every word and reply template is data in the tool's read-data/speech-speed.json.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from functools import cache
from pathlib import Path

from . import voice_tool



@cache
def _data() -> dict:
    return json.loads((voice_tool._runtime.tools_root() / "voice-local-server" / "read-data" / "speech-speed.json").read_text(encoding="utf-8"))


def _file(key: str) -> Path:
    return Path(_data()[key]).expanduser()


def names() -> list[str]:
    """The names on the seat names list (a missing list names nobody)."""
    try:
        return [row["name"] for row in json.loads(_file("seat_names_file").read_text(encoding="utf-8")).get("names", [])]
    except (OSError, ValueError):
        return []


def _seat_voice(name: str) -> str | None:
    try:
        seats = json.loads(_file("seats_file").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return next((seat.get("voice") for seat in seats.values() if seat.get("name") == name), None)


@dataclass(frozen=True)
class Reply:
    text: str  # said back, in plain words
    voice: str | None  # the voice that says it: the seat's own, else the default voice
    command: object  # the tool's Command


def heard(text: str, base_url: str) -> Reply | None:
    """The command in the words, applied on the voice server, or None when the words are not a speech command."""
    grammar = voice_tool.load("speech_speed")
    command = grammar.parse(text, names(), _data())
    if command is None:
        return None
    answer = voice_tool.load("speak_client").speed_set(base_url, grammar.body(command))
    seat = command.seat or (command.path.split("speech.seat.", 1)[1] if command.path.startswith("speech.seat.") else None)
    speed = answer.get("speed")
    return Reply(grammar.reply(command, _data(), speed), _seat_voice(seat) if seat else None, command)
