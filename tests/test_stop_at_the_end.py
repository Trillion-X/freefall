"""A short line that ends in a stop phrase is a stop: "Okay, that's stop now" (his words, plan V32 CC:3578).

Stop phrases stay in src/freefall/hearing.json. A stop word in the middle of a longer line, a question, or a negated
or descriptive use is not a stop.
"""

import pytest

from freefall.audio.utterance import is_stop


@pytest.mark.parametrize(
    "line",
    ["Okay, that's stop now", "stop now", "Stop.", "stop, stop", "hey freefall, stop that", "I need you to stop"],
)
def test_a_short_line_ending_in_a_stop_phrase_stops(line):
    assert is_stop(line) is True


@pytest.mark.parametrize(
    "line",
    [
        "how do I stop the leak",
        "tell me how to stop the leak",
        "don't stop",
        "do not stop now",
        "stop the timer",
        "the timer should stop",
        "Okay, that's stop now. Please, I said stop now, the whole long sentence goes on and on",
    ],
)
def test_a_stop_word_that_is_not_a_command_does_not_stop(line):
    assert is_stop(line) is False
