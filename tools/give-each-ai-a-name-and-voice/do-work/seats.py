"""Seats: each AI seat keeps a person-style spoken call-name, voice, and optional provider.

A seat is one chat or session an AI resumes, named by the caller's key. A seat keeps its
name, voice, and provider metadata when its session resumes.

Naming has ZERO hardcoded finite name list and ZERO ceiling:
1. Existing seat keys always return their saved seat (preserving custom renames and provider).
2. Optional user-owned DATA favorites (`names`, which may be empty `[]`) are used first if free.
3. Otherwise, if the caller supplies a clean `hint` (e.g. workspace/task/role phrase), a short
   human-pronounceable spoken word is extracted (rejecting hex IDs, UUIDs, digits, and generic
   session boilerplate like "agent session 15bit 15").
4. Otherwise, an unlimited, deterministic, collision-free pronounceable spoken call-name is
   synthesized from an open phonetic syllable grammar (2 syllables across >200,000 crisp names,
   automatically expanding to 3+ syllables if ever needed).

Voice assignment balances across live seats by least-used count (preferring matching sex when
available) and never fails when live seats exceed the number of available voices.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from collections import Counter
from pathlib import Path
from typing import Iterable

# Open phonetic syllable grammar (pure phonetic building blocks, zero hardcoded name list).
_ONSETS: tuple[str, ...] = (
    "b", "d", "f", "g", "h", "j", "k", "l", "m", "n",
    "p", "r", "s", "t", "v", "w", "z",
    "ch", "sh", "th", "br", "cr", "dr", "fl", "gr", "kr", "pl", "pr", "tr",
)
_VOWELS: tuple[str, ...] = ("a", "e", "i", "o", "u")
_MEDIALS: tuple[str, ...] = (
    "b", "d", "f", "g", "k", "l", "m", "n", "p", "r", "s", "t", "v", "z",
    "dr", "gr", "ld", "lm", "ln", "lt", "nd", "ns", "nt",
    "rd", "rk", "rl", "rm", "rn", "rt", "st", "tr",
)
_CODAS: tuple[str, ...] = ("", "n", "l", "r", "s", "m", "k", "t", "d", "th", "sh")

# Awkward phonetic clusters and profane/unpleasant substrings to skip during generation.
_AWKWARD_SUBSTRINGS: tuple[str, ...] = (
    "uu", "ii", "wu", "yi", "ji", "qa", "qe", "qi", "qo", "qu",
    "fuk", "fuc", "shit", "shat", "pis", "dik", "dic", "kok", "coc",
    "kum", "cum", "ass", "tit", "fag", "nig", "kik", "spic", "chink",
    "slut", "whor", "cunt", "bitch", "damn", "hell", "porn", "rape",
    "nazi", "kill", "dead", "suck", "crap", "turd", "fart", "butt",
    "anus", "penis", "vag", "sex", "sod", "piss", "cock", "dick",
    "bast", "scum", "slut", "dumb", "jerk", "puke", "snot",
)

# Generic technical/session stopwords never extracted from a caller hint as a spoken call-name.
_HINT_STOPWORDS: frozenset[str] = frozenset({
    "agent", "session", "chat", "thread", "task", "worker", "default", "untitled",
    "new", "main", "tmp", "temp", "test", "bit", "hex", "id", "uuid", "seat",
    "claude", "codex", "neon", "gemini", "openai", "anthropic", "unknown", "none",
    "null", "bot", "assistant", "ai", "llm", "model", "run", "job", "proc", "pid",
    "client", "server", "user", "local", "workspace", "project", "window", "tab",
    "pane", "terminal", "shell", "cli", "app", "tool", "code", "dev", "src", "repo",
    "branch", "git", "dir", "path", "file", "home", "root", "system", "process",
    "instance", "slot", "voice", "audio", "mic", "speaker", "room", "space", "board",
    "screen", "cursor", "panel", "view", "mode", "state", "data", "json", "config",
    "log", "logs", "debug", "error", "info", "warn", "true", "false",
    "the", "and", "for", "with", "from", "this", "that", "into", "onto", "over",
    "under", "about", "your", "our", "their",
})

_ALPHA_RE = re.compile(r"^[A-Za-z]+$")
_PURE_HEX_ALPHA_RE = re.compile(r"^[a-fA-F]{6,}$")
_VOWEL_RE = re.compile(r"[aeiouyAEIOUY]")
_HEAVY_CONSONANTS_RE = re.compile(r"[^aeiouyAEIOUY]{4,}")
_TRIPLE_CHAR_RE = re.compile(r"(.)\1\1", re.IGNORECASE)
_UUID_RE = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)


def _is_clean_spoken_name(word: str) -> bool:
    """True when `word` is a clean, pronounceable, non-hex, non-awkward spoken call-name."""
    if not word or not _ALPHA_RE.match(word):
        return False
    low = word.lower()
    if len(low) < 3 or len(low) > 14:
        return False
    if _PURE_HEX_ALPHA_RE.match(low):
        return False
    if not _VOWEL_RE.search(low):
        return False
    if _HEAVY_CONSONANTS_RE.search(low):
        return False
    if _TRIPLE_CHAR_RE.search(low):
        return False
    for bad in _AWKWARD_SUBSTRINGS:
        if bad in low:
            return False
    return True


def extract_hint_name(hint: str, taken_folded: set[str] | frozenset[str] = frozenset()) -> str | None:
    """Extract a short, clean, human-pronounceable spoken word from `hint`, or None."""
    raw = str(hint or "").strip()
    if not raw or _UUID_RE.match(raw):
        return None
    for token in re.split(r"[^A-Za-z0-9]+", raw):
        if not token:
            continue
        # Reject tokens containing any digits (hex IDs like 15bef015, 15bit, v2, etc.).
        if not _ALPHA_RE.match(token):
            continue
        low = token.lower()
        if len(low) < 3 or len(low) > 12:
            continue
        if low in _HINT_STOPWORDS:
            continue
        if not _is_clean_spoken_name(low):
            continue
        candidate = low.capitalize()
        if candidate.casefold() not in taken_folded:
            return candidate
    return None


def _synthesize_phonetic_candidate(key: str, probe: int) -> str:
    """Synthesize a crisp, deterministic spoken call-name from open phonetic syllables.

    Uses 2 syllables for the first 256 probes (>200,000 combinations), then smoothly adds
    additional syllables so the generator has no finite ceiling.
    """
    digest = hashlib.blake2b(f"{key}\0{probe}".encode("utf-8"), digest_size=24).digest()
    extra_syllables = 0 if probe < 256 else (1 if probe < 1024 else 2)

    o1 = _ONSETS[digest[0] % len(_ONSETS)]
    v1 = _VOWELS[digest[1] % len(_VOWELS)]
    m1 = _MEDIALS[digest[2] % len(_MEDIALS)]
    v2 = _VOWELS[digest[3] % len(_VOWELS)]

    parts = [o1, v1, m1, v2]
    # Avoid identical first two syllables (e.g. "koko", "dodo", "nono").
    if (o1 + v1) == (m1 + v2):
        v2 = _VOWELS[(digest[3] + 1) % len(_VOWELS)]
        parts[3] = v2

    offset = 4
    for _ in range(extra_syllables):
        m_extra = _MEDIALS[digest[offset] % len(_MEDIALS)]
        v_extra = _VOWELS[digest[offset + 1] % len(_VOWELS)]
        parts.extend([m_extra, v_extra])
        offset += 2

    coda = _CODAS[digest[offset] % len(_CODAS)]
    # Avoid awkward coda duplicating final consonant of a cluster or ending on identical letters.
    if coda and parts[-1].endswith(coda):
        coda = ""
    parts.append(coda)

    return "".join(parts).capitalize()


def generate_call_name(
    key: str,
    taken_folded: set[str] | frozenset[str] = frozenset(),
    *,
    hint: str = "",
) -> str:
    """Generate a unique, pronounceable spoken call-name with no finite ceiling."""
    from_hint = extract_hint_name(hint, taken_folded)
    if from_hint is not None:
        return from_hint
    probe = 0
    while True:
        candidate = _synthesize_phonetic_candidate(key, probe)
        if _is_clean_spoken_name(candidate) and candidate.casefold() not in taken_folded:
            return candidate
        probe += 1


class Seats:
    def __init__(
        self,
        store: Path,
        names: list[dict] | None = None,
        voices: list[dict] | None = None,
    ):
        self.store = Path(store)
        self.names: list[dict] = list(names or [])
        self.voices: list[dict] = list(voices or [])
        self.seats: dict[str, dict] = json.loads(self.store.read_text(encoding="utf-8")) if self.store.exists() else {}

    def save(self) -> None:
        self.store.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.store.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.seats, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        os.replace(tmp, self.store)

    def _pick_voice(self, live: Iterable[str], preferred_sex: str | None = None) -> str:
        """Pick a voice balanced by least-used count across live seats (preferring matching sex).

        Never raises even when live seats vastly outnumber available voices.
        """
        if not self.voices:
            return ""
        live_keys = {k for k in live if k in self.seats}
        live_counts = Counter(
            self.seats[k]["voice"] for k in live_keys if self.seats[k].get("voice")
        )
        total_counts = Counter(
            seat["voice"] for seat in self.seats.values() if seat.get("voice")
        )
        best_idx = 0
        best_rank: tuple[int, int, int, int] | None = None
        for idx, voice in enumerate(self.voices):
            vid = str(voice["id"])
            sex_mismatch = 0 if (preferred_sex and voice.get("sex") == preferred_sex) else 1
            rank = (live_counts[vid], sex_mismatch, total_counts[vid], idx)
            if best_rank is None or rank < best_rank:
                best_rank = rank
                best_idx = idx
        return str(self.voices[best_idx]["id"])

    def assign(
        self,
        key: str,
        live: Iterable[str] = (),
        *,
        provider: str = "",
        hint: str = "",
    ) -> dict:
        clean_provider = str(provider or "").strip()
        if key in self.seats:
            existing = self.seats[key]
            if clean_provider and not existing.get("provider"):
                existing["provider"] = clean_provider
                self.save()
            return existing

        taken_folded = {
            str(seat["name"]).casefold()
            for seat in self.seats.values()
            if seat.get("name")
        }

        chosen_name: str | None = None
        preferred_sex: str | None = None

        # 1. Optional user-owned DATA favorites first (may be empty []).
        for entry in self.names:
            raw_name = str(entry.get("name", "")).strip()
            if raw_name and raw_name.casefold() not in taken_folded:
                chosen_name = raw_name
                preferred_sex = entry.get("sex")
                break

        # 2. Unlimited dynamic call-name (clean hint or open phonetic syllable grammar).
        if chosen_name is None:
            chosen_name = generate_call_name(key, taken_folded, hint=hint)

        voice = self._pick_voice(live, preferred_sex=preferred_sex)
        seat: dict = {"name": chosen_name, "voice": voice}
        if clean_provider:
            seat["provider"] = clean_provider
        self.seats[key] = seat
        self.save()
        return self.seats[key]

    def rename(self, key: str, new_name: str) -> dict:
        """Persist a user custom rename for an existing seat."""
        if key not in self.seats:
            raise KeyError(f"unknown seat key: {key!r}")
        clean = str(new_name or "").strip()
        if not clean:
            raise ValueError("seat name must not be empty")
        self.seats[key]["name"] = clean
        self.save()
        return self.seats[key]

    def remove(self, key: str) -> dict | None:
        """Remove a seat by key and save atomically, returning the removed seat or None."""
        removed = self.seats.pop(key, None)
        if removed is not None:
            self.save()
        return removed
