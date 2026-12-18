"""Validate the request before starting a CLI session, including in dry-run mode."""

from unittest.mock import AsyncMock, Mock

import pytest

from freefall import cli


@pytest.mark.parametrize("args", [[], ["--text", ""], ["--text", " \t\n"], ["--live", "--text", "  "]])
def test_empty_run_stops_before_confirmation_or_session_setup(monkeypatch, capsys, args):
    start = AsyncMock(return_value=0)
    confirm = Mock(return_value="live")
    monkeypatch.setattr(cli, "_run_async", start)
    monkeypatch.setattr("builtins.input", confirm)

    assert cli.main(["run", "--provider", "ollama:test", *args]) == 2
    assert "pass --text, --voice/--voice-file or --silent-model" in capsys.readouterr().out
    confirm.assert_not_called()
    start.assert_not_awaited()


@pytest.mark.parametrize("path", ["", " \t "])
@pytest.mark.parametrize("other", [[], ["--voice"], ["--text", "read this"]])
def test_blank_voice_file_never_falls_back_to_another_input(monkeypatch, capsys, path, other):
    start = AsyncMock(return_value=0)
    monkeypatch.setattr(cli, "_run_async", start)
    assert cli.main(["run", "--provider", "fake:demo", "--voice-file", path, *other]) == 2
    assert "--voice-file" in capsys.readouterr().err
    start.assert_not_awaited()


@pytest.mark.parametrize("args", [["--text", "  keep spaces  "], ["--voice"], ["--voice-file", "  voice sample.wav"]])
def test_text_and_voice_requests_reach_session_setup_unchanged(monkeypatch, args):
    start = AsyncMock(return_value=0)
    monkeypatch.setattr(cli, "_run_async", start)

    assert cli.main(["run", "--provider", "fake:demo", *args]) == 0
    start.assert_awaited_once()
    request, _ = start.await_args.args
    assert request.text == ("  keep spaces  " if "--text" in args else None)
    assert request.voice == ("--voice" in args)
    assert request.voice_file == ("  voice sample.wav" if "--voice-file" in args else None)


def test_silent_words_become_the_task_text(monkeypatch, capsys):
    from freefall.audio import silent_words

    start = AsyncMock(return_value=0)
    monkeypatch.setattr(cli, "_run_async", start)
    seen = {}

    def read(model, seconds):
        seen["model"], seen["seconds"] = model, seconds
        return "open my calendar"

    monkeypatch.setattr(silent_words, "read_silent_words", read)
    assert cli.main(["run", "--provider", "fake:demo", "--silent-model", "model.json", "--silent-seconds", "2"]) == 0
    assert seen == {"model": "model.json", "seconds": 2.0}
    request, _ = start.await_args.args
    assert request.text == "open my calendar"
    assert "heard: open my calendar" in capsys.readouterr().out


def test_silent_words_not_sure_enough_stop_before_session_setup(monkeypatch, capsys):
    from freefall.audio import silent_words

    start = AsyncMock(return_value=0)
    monkeypatch.setattr(cli, "_run_async", start)

    def read(model, seconds):
        raise silent_words.SilentWordsFailed("no words sure enough to act on")

    monkeypatch.setattr(silent_words, "read_silent_words", read)
    assert cli.main(["run", "--provider", "fake:demo", "--silent-model", "model.json"]) == 2
    assert "silent words: no words sure enough" in capsys.readouterr().err
    start.assert_not_awaited()


def test_silent_words_and_typed_text_are_not_given_together(monkeypatch, capsys):
    start = AsyncMock(return_value=0)
    monkeypatch.setattr(cli, "_run_async", start)
    assert cli.main(["run", "--provider", "fake:demo", "--silent-model", "m.json", "--text", "hi"]) == 2
    assert "pass one of --silent-model, --text or --voice/--voice-file" in capsys.readouterr().err
    start.assert_not_awaited()
