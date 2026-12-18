"""Speaking speed by spoken command (V51).

"<seat> speak faster", "everyone slower", "<seat> speak at 2.75x", "the <group> group speak slower" and "put <seat> in
the <group> group" change a row of the speed rows file through the voice server, the one writer of those rows
(tools/voice-local-server/serve.mjs: POST /v1/audio/speed/set, GET /v1/audio/speed):

    speech                    everyone
    speech.seat.NAME          one seat (its name from seat-names.json, its voice from seats.json)
    speech.group.A.B          a group, nested to any depth; a seat's row names its group with "group"

This module reads the words and posts the change; it never resolves or writes a speed itself. Every word and number
here is data in src/freefall/hearing.json (speech_speed). There is no ceiling or floor on a speed.
"""

from __future__ import annotations

import json
import os
import re
import urllib.request
from dataclasses import dataclass
from functools import cache
from importlib.resources import files
from pathlib import Path


@cache
def _data() -> dict:
    return json.loads(files("freefall").joinpath("hearing.json").read_text(encoding="utf-8"))["speech_speed"]


def _file(key: str) -> Path:
    return Path(os.path.expanduser(_data()[key]))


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


_NUMBER_WITH_X = re.compile(r"(\d+(?:\.\d+)?)\s*(?:x|times)\b")


def _words(text: str) -> list[str]:
    """Lower-case words and numbers: "2.75x" and "2.75 times" both read as the number 2.75."""
    spaced = _NUMBER_WITH_X.sub(r" \1 ", text.lower())
    return re.findall(r"\d+(?:\.\d+)?|[a-z]+", spaced)


def _is_number(word: str) -> bool:
    return bool(re.fullmatch(r"\d+(?:\.\d+)?", word))


@dataclass(frozen=True)
class Command:
    kind: str  # "speed" or "join"
    path: str  # the row changed: speech, speech.group.A.B or speech.seat.NAME
    seat: str | None  # the seat's name when the command names one
    group: str | None  # the group's path for a group target, or the group a seat joins
    action: str  # "faster", "slower", "set" or "join"
    value: float | None  # the number of a "set" command


def _action(rest: list[str], d: dict) -> tuple[str, float | None] | None:
    numbers = [float(word) for word in rest if _is_number(word)]
    if numbers:
        return ("set", numbers[0]) if numbers[0] > 0 else None
    faster = [word for word in rest if word in d["faster_words"] and word != "speed"]
    if faster or ("speed" in rest and any(word in d["up_words"] for word in rest)):
        return ("faster", None)
    if any(word in d["slower_words"] for word in rest):
        return ("slower", None)
    return None


def parse(text: str, seat_names: list[str]) -> Command | None:
    """The speed or join command the words are, or None when they are not one (then the brain hears them)."""
    d = _data()
    fillers = set(d["fillers"])
    words = _words(text)
    while words and words[0] in fillers:
        words.pop(0)
    # Fillers ("the", "to", "now") are dropped everywhere after the first word, so "put <seat> in the <group> group" is
    # the group named and not "the <group>".
    words = words[:1] + [word for word in words[1:] if word not in fillers]
    if not words or len(words) > 14:
        return None
    by_lower = {name.lower(): name for name in seat_names}
    if words[0] in d["join_words"] and d["group_word"] in words:
        return _join(words, d, by_lower)
    speak = set(d["speak_words"])
    heads = speak | set(d["faster_words"]) | set(d["slower_words"])
    k = next((i for i, word in enumerate(words) if word in heads), None)
    if k is None:
        return None
    target = [word for word in words[:k] if word not in fillers]
    rest = words[k + 1:] if words[k] in speak else words[k:]
    action = _action(rest, d)
    if action is None or not target:  # "speak faster" with nobody named is the brain's, not a command
        return None
    name, value = action
    if len(target) == 1 and target[0] in d["everyone_words"]:
        return Command("speed", "speech", None, None, name, value)
    if len(target) >= 2 and target[-1] == d["group_word"]:
        group = "speech.group." + ".".join(target[:-1])
        return Command("speed", group, None, group, name, value)
    if len(target) == 1 and target[0] in by_lower:
        seat = by_lower[target[0]]
        return Command("speed", f"speech.seat.{seat}", seat, None, name, value)
    return None


def _join(words: list[str], d: dict, by_lower: dict[str, str]) -> Command | None:
    if len(words) < 4 or words[1] not in by_lower:
        return None
    rest = words[2:]
    if rest and rest[0] in ("in", "into", "to"):
        rest = rest[1:]
    if len(rest) < 2 or rest[-1] != d["group_word"]:
        return None
    seat = by_lower[words[1]]
    group = "speech.group." + ".".join(rest[:-1])
    return Command("join", f"speech.seat.{seat}", seat, group, "join", None)


def set_row(base_url: str, body: dict) -> dict:
    """Post one change to the voice server, which writes the row and answers the speed the path has now."""
    request = urllib.request.Request(f"{base_url}/audio/speed/set", data=json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.load(response)


def _shown(speed: float) -> str:
    return f"{speed:.3f}".rstrip("0").rstrip(".")


@dataclass(frozen=True)
class Reply:
    text: str  # said back, in plain words
    voice: str | None  # the voice that says it: the seat's own, else the default voice
    command: Command


def apply(command: Command, base_url: str) -> Reply:
    """Change the command's row through the voice server and say the result, in the seat's voice."""
    d = _data()
    if command.kind == "join":
        set_row(base_url, {"path": command.path, "op": "join", "group": command.group})
        return Reply(d["reply_join"].format(name=command.seat, group=command.group.split("speech.group.", 1)[1].replace(".", " ")),
                     _seat_voice(command.seat), command)
    answer = set_row(base_url, {"path": command.path, "op": command.action, "value": command.value})
    shown = _shown(float(answer["speed"]))
    if command.seat:
        return Reply(d["reply_seat"].format(name=command.seat, speed=shown), _seat_voice(command.seat), command)
    if command.group:
        return Reply(d["reply_group"].format(group=command.group.split("speech.group.", 1)[1].replace(".", " "), speed=shown), None, command)
    return Reply(d["reply_everyone"].format(speed=shown), None, command)


def heard(text: str, base_url: str) -> Reply | None:
    """The command in the words, applied, or None when the words are not a speech command."""
    command = parse(text, names())
    return None if command is None else apply(command, base_url)
