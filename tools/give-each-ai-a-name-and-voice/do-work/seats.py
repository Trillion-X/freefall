"""Seats: each AI seat keeps a person-style name and a voice.

A seat is one chat or session an AI resumes, named by the caller's key. A seat keeps its name and voice when its session
resumes. A new seat gets the next free name and a voice that matches the name's sex and no other seat holds. The caller
gives the names list and the voice list (each voice carries its id and sex); this program keeps the seats in one JSON
file the caller names and saves each change atomically.
"""
from __future__ import annotations

import json
import os
from pathlib import Path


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
            raise ValueError("every name on the seat names list is held; add a name to the names list")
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
