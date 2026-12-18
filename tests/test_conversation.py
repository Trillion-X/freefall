"""Each line is one row of the day's file, with its audio identity; the seed dedup lives in the keeper (V7.1)."""

import json
from datetime import datetime

from freefall.server.conversation import Conversation, audio_identity


def _rows(c: Conversation) -> list[dict]:
    day = datetime.now().astimezone().strftime("%Y-%m-%d")
    path = c.folder / f"{day}.jsonl"
    return [json.loads(x) for x in path.read_text(encoding="utf-8").splitlines()] if path.exists() else []


def test_a_line_is_one_row_with_its_audio_identity(tmp_path):
    c = Conversation(tmp_path)
    c.keep("person", "Clive", "Clive, can you hear me", audio=audio_identity(b"\x00\x01"))
    (row,) = _rows(c)
    assert row["speaker"] == "person" and row["name"] == "Clive" and row["text"] == "Clive, can you hear me"
    assert row["audio"] == audio_identity(b"\x00\x01") and row["audio"].startswith("1f:") and len(row["audio"]) == 67


def test_the_same_words_from_two_microphones_are_two_rows_here_and_one_seed_in_the_keeper(tmp_path):
    c = Conversation(tmp_path)
    c.keep("person", None, "ok", audio=audio_identity(b"mic-a"))
    c.keep("person", None, "ok", audio=audio_identity(b"mic-b"))
    assert len(_rows(c)) == 2  # the keeper dedups on (sender, words): one seed


def test_an_ai_line_has_no_audio_identity(tmp_path):
    c = Conversation(tmp_path)
    c.keep("ai", "Freefall", "ok")
    assert "audio" not in _rows(c)[0] and _rows(c)[0]["speaker"] == "ai"
