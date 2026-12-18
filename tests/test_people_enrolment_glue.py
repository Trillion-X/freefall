"""Freefall's enrolment glue (voice-plan V15): it calls the copied tool:capture-an-enrolment-sample and passes its answer
on. It never captures or measures itself. Tests use a stand-in tool folder; the real folder is tools/know-who-is-in-this."""

import json
import os
import stat

import pytest

from freefall.people.enrolment import Refused, enrol_sample

CONSENT = "She agreed on the call to be known by her voice here."


def stand_in_tool(tmp_path, answer, code=0):
    tool = tmp_path / "know-who-is-in-this"
    (tool / "do-work").mkdir(parents=True)
    script = tool / "do-work" / "capture-an-enrolment-sample.py"
    log = tmp_path / "requests.jsonl"
    script.write_text(
        "import json, sys\n"
        "request = json.loads(sys.stdin.read())\n"
        f"open({str(log)!r}, 'a').write(json.dumps(request) + '\\n')\n"
        f"print(json.dumps({answer!r}))\n"
        f"sys.exit({code})\n"
    )
    script.chmod(script.stat().st_mode | stat.S_IXUSR)
    return tool, log


def test_no_tool_run_without_consent_words(tmp_path):
    tool, log = stand_in_tool(tmp_path, {"person": "ann"})
    for consent in ("", "   ", None):
        with pytest.raises(Refused):
            enrol_sample({"kind": "voice", "name": "Ann", "consent": consent}, tool_dir=tool)
    assert not log.exists(), "no capture is started before the consent words are checked"


def test_the_answer_of_the_tool_is_passed_on_and_the_request_is_sent_unchanged(tmp_path):
    answer = {"person": "ann", "kind": "voice", "samples": 1, "records": []}
    tool, log = stand_in_tool(tmp_path, answer)
    got = enrol_sample({"kind": "voice", "name": "Ann", "consent": CONSENT, "seconds": 6, "out_dir": str(tmp_path / "s")},
                       tool_dir=tool)
    assert got == answer
    sent = json.loads(log.read_text().splitlines()[0])
    assert sent["consent"] == CONSENT and sent["seconds"] == 6


def test_a_refusal_from_the_tool_is_raised_with_its_words(tmp_path):
    tool, _ = stand_in_tool(tmp_path, {"error": "No face was found in that picture."}, code=3)
    with pytest.raises(Refused, match="No face was found"):
        enrol_sample({"kind": "face", "name": "Ann", "consent": CONSENT, "out_dir": str(tmp_path / "s")}, tool_dir=tool)


def test_a_missing_tool_is_a_refusal_not_a_silent_pass(tmp_path):
    with pytest.raises(Refused, match="not copied"):
        enrol_sample({"kind": "voice", "name": "Ann", "consent": CONSENT}, tool_dir=tmp_path / "absent")
