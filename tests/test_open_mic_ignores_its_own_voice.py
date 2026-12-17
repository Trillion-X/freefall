"""A hands-free microphone never takes this Mac's own spoken reply for the person, and never stops hearing the person
while a reply is made, waits or plays (Dec 16 2026 9:00 and 9:12 PM CST: after a say, nothing the person said was heard)."""

import asyncio
import json
import time
from types import SimpleNamespace

from freefall.audio.speak import ECHO_TAIL_S, Speaker
from freefall.config import Config
from freefall.server.session import HEADER, Session

SPEECH = b"\x00\x20" * 2400  # 100 ms of loud PCM16 at 24 kHz
QUIET = b"\x00\x00" * 2400
LINE = "Hi Jibran, this is Claude speaking through Freefall."


def hands_free(monkeypatch, transcripts):
    """A session with an open microphone whose speech-to-text answers `transcripts` in turn; returns (session, feed,
    heard, planned)."""
    heard, planned = [], []

    async def transcribe(pcm, rate):
        text = transcripts.pop(0)
        heard.append(text)
        return text

    async def send(raw):
        json.loads(raw)

    monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
    # The while-talking check has its own test; here only whole utterances are transcribed.
    monkeypatch.setattr("freefall.server.session.OVERTALK", {"check_ms": 10**9, "window_ms": 2000})
    session = Session(
        Config(provider="fake", decider="fake", stt="fake", speak="voice-local"), ws=SimpleNamespace(send=send)
    )

    async def start(text, user=False):
        planned.append(text)

    session.start = start
    seq = 0

    async def feed(chunks):
        nonlocal seq
        for chunk in chunks:
            seq += 1
            await session.receive(HEADER.pack(2, seq / 10, seq) + chunk)
        for _ in range(20):
            await asyncio.sleep(0)

    return session, feed, heard, planned


def saying(speaker, text, done):
    """Speaker.say with a voice server that answers only when `done` is set (a line that is made slowly, waits, or never
    finishes)."""

    async def slow(self, text, voice):
        await done.wait()

    speaker._say = slow.__get__(speaker)
    speaker.say(text)


def test_the_person_is_heard_while_a_line_is_still_being_said(monkeypatch):
    async def run():
        session, feed, heard, planned = hands_free(monkeypatch, ["open my calendar", "and the weather"])
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        done = asyncio.Event()
        saying(session.speaker, LINE, done)  # never finishes during this test
        await feed([SPEECH] * 10 + [QUIET] * 5)
        await feed([SPEECH] * 10 + [QUIET] * 5)
        assert planned == ["open my calendar", "and the weather"]  # each utterance, one after another, no key
        done.set()

    asyncio.run(run())


def test_this_macs_own_line_is_dropped_and_the_next_utterance_is_heard(monkeypatch):
    async def run():
        session, feed, heard, planned = hands_free(
            monkeypatch, ["this is Claude speaking through Freefall", "what time is it"]
        )
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        done = asyncio.Event()
        saying(session.speaker, LINE, done)
        await feed([SPEECH] * 10 + [QUIET] * 5)  # the microphone hears the line
        done.set()
        for _ in range(5):
            await asyncio.sleep(0)
        await feed([SPEECH] * 10 + [QUIET] * 5)  # then the person
        assert heard == ["this is Claude speaking through Freefall", "what time is it"]
        assert planned == ["what time is it"]

    asyncio.run(run())


def test_the_person_talking_over_a_line_keeps_their_words(monkeypatch):
    async def run():
        session, feed, heard, planned = hands_free(monkeypatch, ["stop that and open the forehand video for me"])
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        done = asyncio.Event()
        saying(session.speaker, LINE, done)
        await feed([SPEECH] * 10 + [QUIET] * 5)
        assert planned == ["stop that and open the forehand video for me"]
        done.set()

    asyncio.run(run())


def test_a_line_is_forgotten_once_its_tail_has_passed(monkeypatch):
    async def run():
        speaker = Speaker("http://127.0.0.1:8179/v1")
        done = asyncio.Event()
        saying(speaker, LINE, done)
        assert speaker.own_voice("claude speaking through freefall")
        done.set()
        for _ in range(5):
            await asyncio.sleep(0)
        assert speaker.own_voice("claude speaking through freefall")  # the room still carries it
        later = time.monotonic() + ECHO_TAIL_S + 1
        monkeypatch.setattr("freefall.audio.speak.time.monotonic", lambda: later)
        assert not speaker.own_voice("claude speaking through freefall")  # the person may say the same words later
        assert not speaker.own_voice("")

    asyncio.run(run())


def test_the_person_talking_over_a_line_stops_its_voice_and_this_macs_own_line_does_not(monkeypatch):
    """Dec 17 2026 2:30 PM CST: "you kept talking when I started talking". The person's words stop the line; the
    microphone hearing this Mac's own line (its speaker, no headphones) never does."""

    async def run():
        session, feed, heard, planned = hands_free(
            monkeypatch, ["this is Claude speaking through Freefall", "wait hold on a second"]
        )
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        stops = []

        async def stop():
            stops.append(time.monotonic())

        session.speaker.stop = stop
        done = asyncio.Event()
        saying(session.speaker, LINE, done)
        await feed([SPEECH] * 10 + [QUIET] * 5)  # the microphone hears the line itself
        assert stops == []
        await feed([SPEECH] * 10 + [QUIET] * 5)  # the person talks over it
        assert len(stops) == 1
        assert planned == ["wait hold on a second"]
        done.set()

    asyncio.run(run())


def test_talking_over_a_line_with_no_pause_stops_its_voice_within_the_utterance(monkeypatch):
    """Dec 17 2026 2:47 PM CST: "I'm talking, and you're still talking." Two voices at once never end an utterance,
    so the check runs while it is still open; this Mac's own line alone never stops itself."""

    async def run():
        own = "this is Claude speaking through Freefall"
        session, feed, heard, planned = hands_free(monkeypatch, [own] * 50)
        monkeypatch.setattr("freefall.server.session.OVERTALK", {"check_ms": 500, "window_ms": 2000})
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})
        stops = []

        async def stop():
            stops.append(1)

        session.speaker.stop = stop
        done = asyncio.Event()
        saying(session.speaker, LINE, done)
        await feed([SPEECH] * 30)  # 3 s of only this Mac's line, no pause
        assert stops == []
        session_texts = ["I'm talking and you're still talking"] * 50
        heard_now = []

        async def person(pcm, rate):
            heard_now.append(1)
            return session_texts.pop()

        monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=person))
        await feed([SPEECH] * 10)  # the person starts, still no pause
        assert heard_now and stops, "the line kept playing while the person talked"
        done.set()

    asyncio.run(run())


def test_what_the_person_said_over_a_line_reaches_the_agent_after_it_stops(monkeypatch):
    """Dec 17 2026 2:52 PM CST: the voice stopped, then nothing answered: the utterance mixed the line's words with the
    person's and was dropped as this Mac's own voice."""

    async def run():
        session, feed, heard, planned = hands_free(monkeypatch, [])
        monkeypatch.setattr("freefall.server.session.OVERTALK", {"check_ms": 500, "window_ms": 2000})
        await session.create({"modes": ["dry-run"], "end_on_silence_ms": 300})

        async def stop():
            pass

        session.speaker.stop = stop
        done = asyncio.Event()
        saying(session.speaker, LINE, done)
        mixed = "this is Claude speaking through Freefall okay stop"

        calls = []

        async def transcribe(pcm, rate):
            # The first window checked mid-utterance is the person's; the whole utterance mixes both voices.
            calls.append(len(pcm))
            return "wait stop" if len(calls) == 1 else mixed

        monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=transcribe))
        await feed([SPEECH] * 20 + [QUIET] * 5)
        assert planned == [mixed]
        done.set()

    asyncio.run(run())
