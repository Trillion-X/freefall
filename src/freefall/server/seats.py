"""Seats: each AI seat keeps a person-style name and a voice.

A seat is one chat or session an AI resumes (the listener's chat ids, or its
client name when it has none). A seat keeps its name and voice when its session
resumes. A new seat gets the next free name and a voice that matches the name's
sex and no other seat holds. The names are the person's own list (a JSON file in
the Freefall config folder, never in this repository); the voices are the voice
server's list.
"""
from __future__ import annotations

import json
import os
import sys
import threading
import urllib.request
from pathlib import Path

NAMES_PATH = Path(os.path.expanduser("~/.config/freefall/seat-names.json"))
SEATS_PATH = Path(os.path.expanduser("~/.config/freefall/seats.json"))


def load_names(path: Path = NAMES_PATH) -> list[dict]:
    data = json.loads(Path(path).read_text())
    return [{"name": str(n["name"]).strip(), "sex": n.get("sex")} for n in data["names"] if str(n.get("name", "")).strip()]


def load_voices(base_url: str) -> list[dict]:
    with urllib.request.urlopen(base_url.rstrip("/") + "/audio/voices", timeout=2) as response:
        data = json.load(response)
    return [{"id": v["id"], "sex": v.get("sex")} for v in data.get("voices", []) if not v.get("paid")]


class Seats:
    def __init__(self, store: Path, names: list[dict], voices: list[dict]):
        self.store = Path(store)
        self.names = names
        self.voices = voices
        self.seats: dict[str, dict] = json.loads(self.store.read_text()) if self.store.exists() else {}

    def save(self) -> None:
        self.store.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.store.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.seats, indent=2, ensure_ascii=False) + "\n")
        os.replace(tmp, self.store)

    def assign(self, key: str, live=()) -> dict:
        if key in self.seats:
            return self.seats[key]
        taken_names = {seat["name"] for seat in self.seats.values()}
        name = next((n for n in self.names if n["name"] not in taken_names), None)
        if name is None:
            raise ValueError("every name on the seat names list is held; add a name to seat-names.json")
        held = {self.seats[k]["voice"] for k in live if k in self.seats}
        used = {seat["voice"] for seat in self.seats.values()}

        def pick(same_sex: bool):
            return next((v["id"] for v in self.voices
                         if v["id"] not in held and v["id"] not in used
                         and (not same_sex or (name["sex"] and v["sex"] == name["sex"]))), None)

        voice = pick(True) or pick(False)
        if voice is None:
            voice = next((v["id"] for v in self.voices if v["id"] not in held), None)
        if voice is None:
            raise ValueError("every voice is held by a live seat")
        self.seats[key] = {"name": name["name"], "voice": voice}
        self.save()
        return self.seats[key]


def from_config(base_url: str, names_path: Path = NAMES_PATH, store: Path = SEATS_PATH):
    """Seats for this Freefall, or None when the names list or the voice server is not there."""
    if not Path(names_path).exists():
        return None
    try:
        voices = load_voices(base_url)
    except Exception as exc:  # the voice server is not up yet: the default voice speaks until a restart
        print(f"[freefall] seats off: the voice list at {base_url} did not load ({exc})", file=sys.stderr, flush=True)
        return None
    return Seats(store, load_names(names_path), voices) if voices else None


def greet(base_url: str, name: str, voice: str) -> None:
    """Say "<name> here." in the seat's voice, on a thread: a new seat's first line never waits for the call."""
    body = json.dumps({"input": f"{name} here.", "voice": voice}).encode()

    def run() -> None:
        request = urllib.request.Request(base_url.rstrip("/") + "/audio/say", data=body, headers={"Content-Type": "application/json"})
        try:
            urllib.request.urlopen(request, timeout=300).read()
        except Exception as exc:  # the line is not spoken; the seat keeps its name
            print(f"[freefall] seat greeting not spoken: {exc}", file=sys.stderr, flush=True)

    threading.Thread(target=run, daemon=True).start()
