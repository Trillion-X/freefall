"""One writer per AI chat: words for a chat that is taking a turn wait for it; a run that never ends is a failure (V7.3)."""

import asyncio
import sys

from freefall.server import wake


def test_two_lines_for_one_chat_run_one_after_the_other(tmp_path):
    log = tmp_path / "log.txt"
    argv = [
        sys.executable,
        "-c",
        "import sys,time,pathlib; time.sleep(0.3); pathlib.Path(sys.argv[1]).open('a').write(sys.stdin.read()+'\\n')",
        str(log),
    ]

    async def run():
        return await asyncio.gather(wake.run(argv, "one", "chat-a"), wake.run(argv, "two", "chat-a"))

    assert asyncio.run(run()) == [None, None]
    assert log.read_text().split() == ["one", "two"]


def test_a_run_that_never_ends_is_stopped_and_reported(monkeypatch):
    monkeypatch.setattr(wake, "RUN_LIMIT_S", 0.2)
    argv = [sys.executable, "-c", "import time; time.sleep(5)"]
    reason = asyncio.run(wake.run(argv, "x", "chat-b"))
    assert reason is not None and reason.startswith("no end within 0.2 s")
