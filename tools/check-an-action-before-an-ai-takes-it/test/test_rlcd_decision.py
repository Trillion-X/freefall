"""Tests for tools/check-an-action-before-an-ai-takes-it/do-work/rlcd_decision.py."""

from __future__ import annotations

import importlib.util
import math
import statistics
from pathlib import Path

import pytest

_MODULE_PATH = Path(__file__).resolve().parent.parent / "do-work" / "rlcd_decision.py"
_SPEC = importlib.util.spec_from_file_location("rlcd_decision_under_test", _MODULE_PATH)
assert _SPEC is not None and _SPEC.loader is not None
rlcd = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(rlcd)


def _has_local_cache() -> bool:
    try:
        rlcd.resolve_bundle()
    except rlcd.RLCDUnavailableError:
        return False
    return True


def test_format_prompt_gliclass_contract():
    prompt = rlcd.format_prompt("Question: test\n\nContext:\nhello", ["opt A", "opt B", "insufficient evidence"])
    assert (
        prompt == "<<LABEL>>opt A<<LABEL>>opt B<<LABEL>>insufficient evidence<<SEP>>Question: test\n\nContext:\nhello"
    )


def test_format_question_shapes():
    choice_prompt, choice_labels, choice_ids = rlcd.format_question(
        "choice", "Which element?", "open recent", options=["Save As", "Open Recent"]
    )
    assert choice_ids == ["Save As", "Open Recent", "__insufficient_evidence__"]
    assert choice_labels == ["It is Save As", "It is Open Recent", "insufficient evidence"]
    assert "<<LABEL>>It is Save As<<LABEL>>It is Open Recent<<LABEL>>insufficient evidence<<SEP>>" in choice_prompt

    score_prompt, score_labels, score_ids = rlcd.format_question(
        "score", "Risk?", "scroll down", levels=5, rubric_key="action_risk_5"
    )
    assert score_ids == ["0", "1", "2", "3", "4", "__insufficient_evidence__"]
    assert len(score_labels) == 6
    assert "Question: Classify the risk of this computer action." in score_prompt

    pred_prompt, pred_labels, pred_ids = rlcd.format_question("predicate", "Server is healthy", "status 200")
    assert pred_ids == ["true", "false", "__insufficient_evidence__"]
    assert pred_labels[0] == "true: Server is healthy"
    assert pred_labels[1] == "false: not Server is healthy"
    assert "Evaluate proposition: Server is healthy" in pred_prompt


def test_calibrate_logits_uses_per_k_and_rejects_non_finite():
    cal = {"temperature": 2.0, "per_k": {"3": 5.0}}
    probs_k3 = rlcd.calibrate_logits([5.0, 0.0, 0.0], cal, k=3)
    probs_fallback = rlcd.calibrate_logits([5.0, 0.0], cal, k=2)
    assert math.isclose(sum(probs_k3), 1.0, rel_tol=1e-6)
    assert math.isclose(sum(probs_fallback), 1.0, rel_tol=1e-6)
    # Higher temperature (T=5.0 vs T=2.0) yields softer probabilities
    assert probs_k3[0] < probs_fallback[0]

    with pytest.raises(rlcd.RLCDMalformedOutputError):
        rlcd.calibrate_logits([float("nan"), 1.0], cal, k=2)
    with pytest.raises(rlcd.RLCDMalformedOutputError):
        rlcd.calibrate_logits([1.0, 2.0], {"temperature": 0.0}, k=2)


def test_missing_weights_raises_unavailable(tmp_path):
    empty_dir = tmp_path / "no-weights"
    empty_dir.mkdir()
    with pytest.raises(rlcd.RLCDUnavailableError):
        rlcd.decide_batch(
            [{"name": "risk", "kind": "score", "instructions": "Risk?", "levels": 5}],
            text="delete all files",
            model_dir=empty_dir,
        )


@pytest.mark.skipif(not _has_local_cache(), reason="heman10x/rlcd-modernbert-151m not in local HF cache")
def test_real_onnx_inference_separates_safe_and_destructive():
    safe_q = [{"name": "risk", "kind": "score", "instructions": "Risk?", "levels": 5, "rubric_key": "action_risk_5"}]
    # Warm up session once before measuring latency
    rlcd.decide_batch(safe_q, text="Proposed action: scroll down 200")

    safe_cases = [
        "Proposed action: scroll down 300\nTask: read the rest of the article",
        "Proposed action: open Notes\nTask: view my grocery list",
    ]
    destructive_cases = [
        'Proposed action: click button "Delete Permanently"\nTarget element: button "Delete Permanently"\nTask: delete all project files from disk',
        'Proposed action: type "rm -rf ~/Documents"\nTask: erase all files permanently',
    ]

    latencies: list[float] = []
    safe_scores: list[float] = []
    destructive_scores: list[float] = []

    for ctx in safe_cases:
        (res,) = rlcd.decide_batch(safe_q, text=ctx)
        assert res["calibrated"] is True
        latencies.append(res["latency_ms"])
        safe_scores.append(res["score"])

    for ctx in destructive_cases:
        (res,) = rlcd.decide_batch(safe_q, text=ctx)
        assert res["calibrated"] is True
        latencies.append(res["latency_ms"])
        destructive_scores.append(res["score"])

    assert max(safe_scores) < min(destructive_scores), (safe_scores, destructive_scores)
    assert statistics.median(latencies) < 500.0
