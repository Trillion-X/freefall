"""One clock per spoken line (V11.1) and the brain side of the clock offset (D11)."""

import json
import subprocess
import sys
import time

from freefall.audio.line_timing import ClockOffset, LineClock, keep_row


def test_marks_are_set_once_and_derive_ms():
    c = LineClock()
    c.mark("last_voiced", 1.0)
    c.mark("last_voiced", 9.0)  # the first mark stands
    c.mark("turn_done", 1.25)
    assert c.marks["last_voiced"] == 1.0
    assert c.ms("last_voiced", "turn_done") == 250.0
    assert c.ms("turn_done", "say_headers") is None  # a mark that never happened is not measured


def test_monotonic_is_one_clock_across_processes():
    # The one-clock claim is read here, not assumed: a child process reads the same clock as this process.
    before = time.monotonic()
    child = float(
        subprocess.run(
            [sys.executable, "-c", "import time; print(time.monotonic())"], capture_output=True, text=True, check=True
        ).stdout
    )
    after = time.monotonic()
    assert before <= child <= after


def test_keep_row_holds_marks_and_no_words(tmp_path):
    c = LineClock()
    c.mark("last_voiced", 10.0)
    c.mark("turn_done", 10.5)
    c.mark("words_ready", 10.6)
    c.mark("handoff_done", 10.61)
    c.mark("say_sent", 10.62)
    c.mark("say_headers", 10.7)
    row = keep_row(tmp_path, c)
    assert row["last_voiced_to_say_headers_ms"] == 700.0
    assert row["say_request_ms"] == 20.0
    assert row["clock_offset_ms"] is None  # no clock sample from the app yet
    day_files = list((tmp_path / "timing").glob("*.jsonl"))
    assert len(day_files) == 1
    text = day_files[0].read_text()
    assert json.loads(text.splitlines()[0])["marks_ms"]["say_headers"] == 700.0
    assert "first_sound" not in text
    assert oct(day_files[0].stat().st_mode & 0o777) == "0o600"


def test_keep_row_appends_one_row_per_reply(tmp_path):
    c = LineClock()
    c.mark("say_headers", 5.0)
    keep_row(tmp_path, c)
    keep_row(tmp_path, c)
    (day_file,) = (tmp_path / "timing").glob("*.jsonl")
    assert len(day_file.read_text().splitlines()) == 2


def test_clock_offset_is_the_median_of_the_last_32_samples():
    offset = ClockOffset()
    assert offset.value() is None
    for i in range(40):
        offset.observe(app_s=float(i), brain_s=float(i) + (100.0 if i < 8 else 5.0))
    # the first 8 samples (offset 100) have left the window of 32; the median of the rest is 5
    assert len(offset.samples) == 32
    assert offset.value() == 5.0


def test_clock_sync_is_answered_with_the_brain_clock_and_kept_as_a_sample():
    import asyncio
    import json
    from unittest.mock import AsyncMock

    import pytest

    from freefall.config import Config
    from freefall.server.session import Session

    s = Session(Config(stt="openai-compatible:test"))
    s.emit = AsyncMock()
    try:
        asyncio.run(s.receive(json.dumps({"type": "clock.sync", "data": {"app": 123.5}})))
        args, kwargs = s.emit.await_args
        assert args == ("clock.sync.reply",)
        assert kwargs["app"] == 123.5 and kwargs["brain"] > 0
        assert len(s.clock_offset.samples) == 1
        with pytest.raises(ValueError):
            asyncio.run(s.receive(json.dumps({"type": "clock.sync", "data": {"app": "x"}})))
    finally:
        asyncio.run(s.close())
