"""The voice gate on made-up voices: each "person" is one axis of the vector space with a little noise, so two samples of one
person are alike and two people are not. The verdict is the copied know-who-is-in-this tool's own rule (who_is_in.best_of
with VOICE_RULES); the gate adds only the `me` flag as the person it lets through."""

import importlib.util
import random
import sys
import unittest
from pathlib import Path

from freefall.audio import voice_gate

TOOL = Path(voice_gate.TOOL)
_spec = importlib.util.spec_from_file_location("who_is_in_under_test", TOOL / "read-data" / "who_is_in.py")
w = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(w)

AXIS = {"me": 0, "other": 1, "stranger": 2}
RNG = random.Random(7)


def sample(axis, size=256, noise=0.03, mix=None):
    """One measurement of a made-up voice: its axis, or a mix of its axis and another's, plus noise."""
    vector = [RNG.uniform(-noise, noise) for _ in range(size)]
    if mix is None:
        vector[AXIS[axis]] += 1.0
    else:
        vector[AXIS[axis]] += 0.5
        vector[AXIS[mix]] += 0.5
    return w.unit(vector)


def print_of(name, axis, me=False):
    return {"person": name, "name": name.title(), "me": me, "samples": [sample(axis), sample(axis)]}


def prints():
    return [print_of("enrolled-me", "me", me=True), print_of("enrolled-other", "other")]


class Verdict(unittest.TestCase):
    def test_a_line_in_the_enrolled_me_voice_passes(self):
        self.assertEqual(voice_gate.verdict_of(w, sample("me"), prints()), "me")

    def test_another_enrolled_voice_is_dropped(self):
        self.assertEqual(voice_gate.verdict_of(w, sample("other"), prints()), "other")

    def test_an_unknown_voice_is_dropped(self):
        self.assertEqual(voice_gate.verdict_of(w, sample("stranger"), prints()), "other")

    def test_a_voice_that_could_be_two_people_is_unsure_and_dropped(self):
        self.assertEqual(voice_gate.verdict_of(w, sample("me", mix="other"), prints()), "unsure")

    def test_a_line_too_short_to_measure_is_short(self):
        self.assertEqual(voice_gate.verdict_of(w, None, prints()), "short")

    def test_the_me_print_is_found_by_its_flag_not_its_name(self):
        renamed = [print_of("renamed-me", "me", me=True), print_of("enrolled-other", "other")]
        self.assertEqual(voice_gate.verdict_of(w, sample("me"), renamed), "me")

    def test_the_gate_uses_the_tools_rules_as_data(self):
        self.assertEqual(voice_gate.TOOL, TOOL)
        self.assertEqual(w.VOICE_RULES["person_at_least"], 0.62)
        self.assertEqual(w.VOICE_RULES["sure_by"], 0.05)

    def test_one_me_print_is_required_before_any_line_is_judged(self):
        gate = voice_gate.VoiceGate(lambda line: None)
        gate._ready = "ValueError: exactly one voice print must be marked me"
        self.assertIsNone(gate.start(b"\x00\x00" * 2400))


if __name__ == "__main__":
    unittest.main()
