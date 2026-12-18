"""The voice gate's Freefall side on made-up voices. The verdict is the copied know-who-is-in-this tool's judge_me (its own
tests live in the tool); these tests check the glue: the print marked me is required, a line is judged by the tool and
logged with its ms, and the gate is off, logged once, when the voice model or the print marked me is missing."""

import asyncio
import json
import random
import tempfile
import unittest
from pathlib import Path

from freefall.audio import voice_gate

TOOL = voice_gate.TOOL
who_is_in = voice_gate._load(TOOL / "read-data" / "who_is_in.py", "voice_gate_test_who_is_in")

AXIS = {"me": 0, "other": 1}
RNG = random.Random(7)


def sample(axis, size=256, noise=0.03):
    """One measurement of a made-up voice: its axis plus noise."""
    vector = [RNG.uniform(-noise, noise) for _ in range(size)]
    vector[AXIS[axis]] += 1.0
    return who_is_in.unit(vector)


def print_of(name, axis, me=False):
    return {"person": name, "name": name.title(), "me": me, "samples": [sample(axis), sample(axis)]}


def prints():
    return [print_of("enrolled-me", "me", me=True), print_of("enrolled-other", "other")]


def judged(vector, ms):
    """Runs gate.judge on a finished measurement of (vector, ms) and returns (verdict, log lines)."""
    lines = []
    gate = voice_gate.VoiceGate(lines.append)
    gate._ready = (who_is_in, None, prints())

    async def run():
        done = asyncio.get_running_loop().create_future()
        done.set_result((vector, ms))
        return await gate.judge(done)

    return asyncio.run(run()), lines


class Judging(unittest.TestCase):
    def test_the_enrolled_me_line_is_me_and_logged_with_its_ms(self):
        verdict, lines = judged(sample("me"), 31.4)
        self.assertEqual(verdict, "me")
        self.assertEqual(lines, ["voice gate: me in 31 ms"])

    def test_another_enrolled_voice_is_other(self):
        self.assertEqual(judged(sample("other"), 30.0)[0], "other")

    def test_a_line_too_short_to_measure_is_short(self):
        self.assertEqual(judged(None, 2.0)[0], "short")

    def test_the_gate_judges_with_the_copied_tool(self):
        self.assertEqual(voice_gate.TOOL, TOOL)
        self.assertTrue(hasattr(who_is_in, "judge_me"))


class Off(unittest.TestCase):
    def test_without_the_print_marked_me_the_gate_is_off_and_says_why_once(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "voice-print.json"
            path.write_text(json.dumps({"enrolled-other": print_of("enrolled-other", "other")}), encoding="utf-8")
            saved = voice_gate.PRINTS
            voice_gate.PRINTS = path
            try:
                lines = []
                gate = voice_gate.VoiceGate(lines.append)
                self.assertIsNone(gate.start(b"\x00\x00" * 2400))
                self.assertIsNone(gate.start(b"\x00\x00" * 2400))
            finally:
                voice_gate.PRINTS = saved
        self.assertEqual(len(lines), 1)
        self.assertIn("exactly one voice print must be marked me", lines[0])


class ShortLines(unittest.TestCase):
    """A line too short to judge goes on only when it is a stop or pause phrase from the hearing rows."""

    def test_a_short_stop_phrase_goes_on(self):
        from freefall.audio.utterance import is_stop

        self.assertTrue(is_stop("stop"))
        self.assertTrue(voice_gate.lets_through(*judged_short("stop", is_stop)))

    def test_a_short_pause_phrase_goes_on(self):
        from freefall.server.mic import Mic

        self.assertTrue(voice_gate.lets_through(*judged_short("pause", lambda t: Mic().heard_pause(t))))

    def test_a_short_line_that_is_not_a_phrase_is_dropped(self):
        from freefall.audio.utterance import is_stop

        self.assertFalse(voice_gate.lets_through(*judged_short("mm", is_stop)))

    def test_a_stop_word_from_another_voice_is_dropped(self):
        self.assertFalse(voice_gate.lets_through("other", True))
        self.assertFalse(voice_gate.lets_through("unsure", True))
        self.assertTrue(voice_gate.lets_through("me", False))


def judged_short(text, phrase_test):
    """The verdict for a line too short to measure (no vector) and whether its words are a stop or pause phrase."""
    return judged(None, 2.0)[0], phrase_test(text)


if __name__ == "__main__":
    unittest.main()
