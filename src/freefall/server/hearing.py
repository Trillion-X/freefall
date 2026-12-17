"""What the user says reaches the agent they are talking to.

Every MCP client (a Claude chat, Codex, any other agent) is one `client` id
of the brain's control channel. A client that calls `listen` becomes a
listener, optionally under the name it chose. Each final push-to-talk
transcript goes to one listener: the one whose name the user says, else the
listener that called the brain most recently. While no listener is alive the
transcript goes to the planner as before.

An utterance waits in its listener's queue until that listener asks for it,
so nothing said between two `listen` calls is lost.
"""

from __future__ import annotations

import asyncio
import re
import time
from collections import deque
from dataclasses import dataclass, field
from datetime import datetime

# A listener that has not called the brain for this long is gone (its chat
# closed): what the user says next goes to someone else, or to the planner.
LISTENER_TTL_S = 600.0
# Utterances held for a listener that is not waiting right now.
QUEUE_MAX = 32
MAX_NAME_CHARS = 64
MAX_LISTEN_S = 600.0


@dataclass
class Listener:
    client: str
    name: str | None = None
    active: float = 0.0  # monotonic time of its last call to the brain
    listens: bool = False  # it called `listen` at least once
    heard: deque = field(default_factory=lambda: deque(maxlen=QUEUE_MAX))
    wake: asyncio.Event = field(default_factory=asyncio.Event)


def clean_name(name) -> str | None:
    if name is None:
        return None
    if not isinstance(name, str) or len(name) > MAX_NAME_CHARS:
        raise ValueError(f"name must be text of at most {MAX_NAME_CHARS} characters")
    return name.strip() or None


def name_pattern(name: str) -> re.Pattern:
    """`freefall-voices` matches "freefall voices", "Freefall-Voices" and
    "freefallvoices"; never a part of a longer word."""
    words = re.findall(r"[^\W_]+", name)
    return re.compile(r"(?<![^\W_])" + r"[\s\-_]*".join(map(re.escape, words)) + r"(?![^\W_])", re.IGNORECASE)


class Hearing:
    def __init__(self, clock=time.monotonic, ttl_s: float = LISTENER_TTL_S):
        self.clock = clock
        self.ttl_s = ttl_s
        self.listeners: dict[str, Listener] = {}
        # {agent name -> voice row id} from the app's voices.set: an agent's
        # `say` lines are spoken in its voice (audio/speak.py). "Freefall" names
        # the planner's own lines.
        self.voices: dict[str, str] = {}

    def voice_for(self, client: str | None) -> str | None:
        """The voice row the app set for `client`'s name (voices.set), if any."""
        listener = self.listeners.get(client) if client else None
        return self.voices.get(listener.name) if listener and listener.name else None

    def touch(self, client: str, name: str | None = None) -> Listener:
        """`client` called the brain (any operation): it is the most recently active."""
        if not isinstance(client, str) or not 1 <= len(client) <= 128:
            raise ValueError("invalid client")
        listener = self.listeners.get(client) or self.listeners.setdefault(client, Listener(client))
        listener.active = self.clock()
        if name is not None:
            listener.name = name
        return listener

    def alive(self) -> list[Listener]:
        now = self.clock()
        for client in [c for c, x in self.listeners.items() if now - x.active > self.ttl_s and not x.heard]:
            del self.listeners[client]
        return [x for x in self.listeners.values() if x.listens and now - x.active <= self.ttl_s]

    def addressee(self, text: str, named_only: bool = False) -> tuple[Listener, str | None] | None:
        """The listener the user named (earliest name in the text), else the
        most recently active one (never with `named_only`, the talk mode's
        `addressed_only`: an agent's name is the wake word); None when
        nobody listens."""
        listeners = self.alive()
        if not listeners:
            return None
        named = [(m.start(), -len(x.name), x) for x in listeners if x.name and (m := name_pattern(x.name).search(text))]
        if named:
            x = min(named, key=lambda n: n[:2])[2]
            return x, x.name
        return None if named_only else (max(listeners, key=lambda x: x.active), None)

    def deliver(self, text: str, named_only: bool = False) -> dict | None:
        """Queue `text` for its addressee; the utterance, or None when no agent listens (or none is named)."""
        target = self.addressee(text, named_only)
        if target is None:
            return None
        listener, named = target
        heard = dict(
            text=text,
            heard_at=datetime.now().astimezone().isoformat(timespec="seconds"),
            addressed=named,
            to=listener.name or listener.client,
        )
        listener.heard.append(heard)
        listener.wake.set()
        return heard

    async def next(self, client: str, name: str | None, timeout_s: float, gone=None) -> dict | None:
        """The next utterance for `client`, or None after `timeout_s` or once
        `gone` (the caller hung up) completes."""
        if not 0 < timeout_s <= MAX_LISTEN_S:
            raise ValueError(f"timeout_s must be more than 0 and at most {MAX_LISTEN_S:.0f}")
        listener = self.touch(client, clean_name(name))
        listener.listens = True
        try:
            async with asyncio.timeout(timeout_s):
                while not listener.heard:
                    listener.wake.clear()
                    waits = [asyncio.ensure_future(listener.wake.wait())]
                    if gone is not None:
                        waits.append(gone)
                    done, _ = await asyncio.wait(waits, return_when=asyncio.FIRST_COMPLETED)
                    if not waits[0].done():
                        waits[0].cancel()
                    if gone is not None and gone in done:
                        return None
        except TimeoutError:
            return None
        finally:
            listener.active = self.clock()
        return listener.heard.popleft()

    def give_back(self, client: str, heard: dict) -> None:
        """An utterance taken by a caller that hung up before it was sent."""
        listener = self.listeners.get(client)
        if listener is not None:
            listener.heard.appendleft(heard)
            listener.wake.set()
