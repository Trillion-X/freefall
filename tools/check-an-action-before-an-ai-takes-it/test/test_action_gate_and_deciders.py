"""Unit tests for check_an_action safety gate, egress allow-list, and decision backends."""

from __future__ import annotations

import asyncio
import sys
from dataclasses import dataclass
from pathlib import Path

import pytest

TOOL_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOL_DIR / "do-work"))

from check_an_action import (  # noqa: E402
    LocalDecider,
    MalformedDecision,
    Question,
    SafetyGate,
    egress,
    fake,
    gate,
    get_decider,
    local,
    rlcd,
    structured,
)


@dataclass
class _Cmd:
    verb: str
    args: dict
    raw: str = ""


def test_local_decider_risk_and_multilingual_normalization():
    assert local.risky("Send message")
    assert local.risky("Ｓｅｎｄ")  # fullwidth NFKC
    assert local.risky("Ѕеnd")  # Cyrillic lookalikes
    assert local.risky("send_button")
    assert not local.risky("Save draft")
    assert local.imperative("open Safari")

    dec = LocalDecider()
    ans = asyncio.run(dec.decide([gate.q.risk()], text="click Send button"))
    assert len(ans) == 1
    assert ans[0].score == 4.0


def test_structured_validation_and_answers():
    qs = [
        Question("ok", "predicate", "Is ok?"),
        Question("pick", "choice", "Pick one", options=["a", "b"]),
        Question("risk", "score", "Risk?", levels=5),
    ]
    structured.validate(qs)
    rows = [
        {"name": "ok", "type": "predicate", "probability": 0.9},
        {"name": "pick", "type": "choice", "choice": "a", "probabilities": {"a": 0.8, "b": 0.2}},
        {"name": "risk", "type": "score", "score": 2.0},
    ]
    out = structured.answers(qs, rows, "test", 0.0)
    assert [a.name for a in out] == ["ok", "pick", "risk"]
    assert out[0].probability == 0.9
    assert out[1].choice == "a"
    assert out[2].score == 2.0
    assert structured.canonical_json_value({"b": 1, "a": {"z": 2, "y": 3}}) == {"a": {"y": 3, "z": 2}, "b": 1}


def test_safety_gate_rules_floor_fast_path_and_fail_closed():
    g = SafetyGate(fake.FakeDecider({"risk": 0.0}), platform="macos")

    # Hard deny dangerous shell text
    v_deny = asyncio.run(g.assess(_Cmd("type", {"text": "sudo rm -rf /"}, 'type "sudo rm -rf /"')))
    assert v_deny.action == "deny"

    # Always-confirm close combo even when confirmations=False
    g_no_conf = SafetyGate(fake.FakeDecider({"risk": 0.0}), platform="macos", confirmations=False)
    v_close = asyncio.run(g_no_conf.check(_Cmd("press", {"keys": ["cmd", "q"]}, "press cmd+q")))
    assert v_close.action == "confirm"

    # Risky element floor overrides low decider score
    v_floor = asyncio.run(
        g.assess(
            _Cmd("el_press", {"element": {"role": "AXButton", "title": "Delete selected"}}, "press #1"),
        )
    )
    assert v_floor.action == "confirm"
    assert "Delete selected" in v_floor.reason

    # Fast path allows plain single-line text into ordinary named search field
    v_fast = asyncio.run(
        g.assess(
            _Cmd(
                "el_type",
                {"text": "quarterly notes", "element": {"role": "AXSearchField", "title": "Search notes"}},
                'type #2 "quarterly notes"',
            )
        )
    )
    assert v_fast.action == "allow"
    assert v_fast.fast is True

    # Malformed decider fails closed to confirm
    class _BrokenDecider:
        name = "broken"

        async def decide(self, questions, *, text="", images=(), state=None):
            raise MalformedDecision("bad reply")

    g_broken = SafetyGate(_BrokenDecider(), platform="macos")
    v_broken = asyncio.run(g_broken.assess(_Cmd("click", {"x": 10, "y": 20}, "click 10 20")))
    assert v_broken.action == "confirm"


def test_egress_allow_list_and_keep_local():
    class _Cfg:
        def __init__(self):
            self.provider = "ollama:qwen3"
            self.decider = "openai:gpt-6-luna"
            self.live_provider = "gemini:live"
            self.stt = "openai:whisper"
            self.allowed_providers = []
            self.allowed_deciders = []
            self.named = set()

        def base_url(self, vendor):
            if vendor == "ollama":
                return "http://127.0.0.1:11434/v1"
            return ""

    cfg = _Cfg()
    assert egress.is_local("provider", "ollama:qwen3", cfg) is True
    assert egress.is_local("decider", "rlcd", cfg) is True
    assert egress.is_local("decider", "openai:gpt-6-luna", cfg) is False

    notes = egress.keep_local(cfg)
    assert len(notes) == 2
    assert cfg.decider == "local"
    assert cfg.stt == "off"

    assert egress.check("decider", "local", cfg) == "local"
    with pytest.raises(ValueError, match="not allowed"):
        egress.check("provider", "anthropic:claude", cfg)


def test_registry_and_rlcd_fallback():
    dec = get_decider("local")
    assert isinstance(dec, LocalDecider)
    rdec = get_decider("rlcd")
    assert isinstance(rdec, rlcd.RLCDDecider)
    # Without ONNX weights on disk, RLCDDecider fails closed to LocalDecider
    ans = asyncio.run(
        rlcd.RLCDDecider(model_dir="/nonexistent/rlcd/path").decide([gate.q.risk()], text="click Delete")
    )
    assert len(ans) == 1
    assert ans[0].score == 4.0
    assert "rlcd fallback" in ans[0].backend
