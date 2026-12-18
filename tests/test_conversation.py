"""One row per line said, however many microphones heard it (V7.1)."""

import json
import time
from datetime import datetime

from freefall.server import conversation
from freefall.server.conversation import Conversation, line_key


def _rows(c: Conversation) -> list[dict]:
    day = datetime.now().astimezone().strftime("%Y-%m-%d")
    path = c.folder / f"{day}.jsonl"
    return [json.loads(x) for x in path.read_text(encoding="utf-8").splitlines()] if path.exists() else []


def test_the_same_line_from_two_microphones_is_one_row(tmp_path):
    c = Conversation(tmp_path)
    assert c.keep("person", None, "Claude, can you hear me") is True
    assert c.keep("person", None, "Claude, can you hear me") is False
    assert len(_rows(c)) == 1


def test_case_and_spaces_do_not_make_a_new_line(tmp_path):
    c = Conversation(tmp_path)
    assert c.keep("person", None, "Claude  can you hear me") is True
    assert c.keep("person", None, "claude can you hear me") is False
    assert len(_rows(c)) == 1


def test_the_same_words_said_again_later_are_kept_twice(tmp_path, monkeypatch):
    monkeypatch.setattr(conversation, "KEY_WINDOW_S", 0.001)
    c = Conversation(tmp_path)
    assert c.keep("person", None, "yes") is True
    time.sleep(0.01)
    assert c.keep("person", None, "yes") is True
    assert len(_rows(c)) == 2


def test_a_row_names_its_key(tmp_path):
    c = Conversation(tmp_path)
    c.keep("person", None, "hi")
    assert _rows(c)[0]["key"] == line_key("person", "hi")


def test_a_person_line_and_an_ai_line_with_the_same_words_are_both_kept(tmp_path):
    c = Conversation(tmp_path)
    assert c.keep("person", None, "ok") is True
    assert c.keep("ai", "Freefall", "ok") is True
    assert [r["speaker"] for r in _rows(c)] == ["person", "ai"]
