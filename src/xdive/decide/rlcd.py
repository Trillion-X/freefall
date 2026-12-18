"""Thin glue calling canonical tool-registry tools/check-an-action-before-an-ai-takes-it
(`do-work/rlcd_decision.py`) as an offline, calibrated local non-autoregressive decider.

Zero ONNX, tokenization, calibration, or prompt-formatting logic lives here: every
decision delegates to `tools/check-an-action-before-an-ai-takes-it/do-work/rlcd_decision.py`
with its DATA config in `read-data/rlcd-decision.json`.

If the canonical tool module, `onnxruntime`/`tokenizers`, or local model weights are
absent, this adapter fails closed to the conservative `LocalDecider` heuristic.
Corrupted or non-finite ONNX outputs raise `MalformedDecision` so the safety gate asks.
"""

from __future__ import annotations

import asyncio
import importlib.util
import os
from pathlib import Path
from typing import Any, Sequence

from .. import tools_root
from ..types import Frame
from .base import Answer, MalformedDecision, Question
from .local import LocalDecider
from .structured import validate

DEFAULT_MODEL = "heman10x/rlcd-modernbert-151m"
_REL = Path("check-an-action-before-an-ai-takes-it") / "do-work" / "rlcd_decision.py"
_ENV_MODEL_DIRS = ("XDIVE_RLCD_MODEL_DIR", "FREEFALL_RLCD_MODEL_DIR")
_ENGINE_CACHE: dict[Path, Any] = {}


def module_path() -> Path:
    """Locate canonical rlcd_decision.py in staged brain tools or the tool registry."""
    bundled = tools_root.root() / _REL
    if bundled.exists():
        return bundled
    reg = Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))
    candidate = reg / "tools" / _REL
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical rlcd_decision module not found at {bundled} or {candidate}")


def _load_engine() -> Any:
    path = module_path().resolve()
    cached = _ENGINE_CACHE.get(path)
    if cached is not None:
        return cached
    spec = importlib.util.spec_from_file_location("xdive_tool_rlcd_decision", path)
    if spec is None or spec.loader is None:
        raise FileNotFoundError(f"unable to load canonical rlcd_decision module from {path}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    _ENGINE_CACHE[path] = mod
    return mod


def _to_engine_questions(questions: Sequence[Question]) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for q in questions:
        item: dict[str, Any] = {
            "name": q.name,
            "kind": q.kind,
            "instructions": q.instructions,
        }
        if q.kind == "choice":
            item["options"] = list(q.options or [])
        elif q.kind == "score":
            levels = q.levels or 5
            item["levels"] = levels
            if q.name == "risk" and levels == 5:
                item["rubric_key"] = "action_risk_5"
        rows.append(item)
    return rows


class RLCDDecider:
    """Offline calibrated ModernBERT/RLCD ONNX decider backed by check-an-action-before-an-ai-takes-it."""

    text_only = True

    def __init__(self, model: str = "", *, model_dir: str | Path | None = None):
        self.model = (model or "").strip() or DEFAULT_MODEL
        self.model_dir = model_dir
        self.name = f"rlcd:{self.model}"
        self._fallback = LocalDecider()

    async def _fallback_decide(
        self,
        questions: list[Question],
        *,
        text: str,
        images: Sequence[Frame],
        state: dict | None,
        reason: str,
    ) -> list[Answer]:
        answers = await self._fallback.decide(questions, text=text, images=images, state=state)
        tag = f"local (rlcd fallback: {reason})"
        for ans in answers:
            ans.backend = tag
        return answers

    async def decide(
        self,
        questions: list[Question],
        *,
        text: str = "",
        images: Sequence[Frame] = (),
        state: dict | None = None,
    ) -> list[Answer]:
        if not questions:
            return []
        validate(questions)
        if images and not text and not state:
            raise ValueError("RLCD decider reads text only and got only a screenshot")

        try:
            engine = _load_engine()
        except FileNotFoundError:
            return await self._fallback_decide(
                questions, text=text, images=images, state=state, reason="tool_unavailable"
            )

        payload = _to_engine_questions(questions)
        try:
            rows = await asyncio.to_thread(
                engine.decide_batch,
                payload,
                text=text,
                state=state,
                model_spec=self.model,
                model_dir=self.model_dir,
                env_vars=_ENV_MODEL_DIRS,
            )
        except engine.RLCDUnavailableError as exc:
            return await self._fallback_decide(
                questions, text=text, images=images, state=state, reason=type(exc).__name__
            )
        except engine.RLCDMalformedOutputError:
            raise MalformedDecision("RLCD engine returned unusable logits") from None

        out: list[Answer] = []
        for q, row in zip(questions, rows):
            ans = Answer(
                name=q.name,
                kind=q.kind,
                probabilities=row.get("probabilities"),
                latency_ms=float(row.get("latency_ms", 0.0)),
                backend=self.name,
                confidence=row.get("confidence"),
            )
            if q.kind == "predicate":
                ans.probability = float(row["probability"])
            elif q.kind == "choice":
                ans.choice = str(row["choice"])
            else:
                ans.score = float(row["score"])
            out.append(ans)
        return out


def create(spec_rest: str, config) -> RLCDDecider:
    return RLCDDecider(spec_rest)
