"""Offline calibrated local non-autoregressive RLCD decider adapter.

Delegates inference to sibling `do-work/rlcd_decision.py` with DATA config in
`read-data/rlcd-decision.json`. Fails closed to `LocalDecider` when ONNX
runtimes or local weights are unavailable, and raises `MalformedDecision` on
corrupted or non-finite ONNX outputs so the safety gate asks.
"""

from __future__ import annotations

import asyncio
import importlib.util
from pathlib import Path
from typing import Any, Sequence

from .base import Answer, Frame, MalformedDecision, Question
from .local import LocalDecider
from .structured import validate

DEFAULT_MODEL = "heman10x/rlcd-modernbert-151m"
DEFAULT_ENV_MODEL_DIRS: tuple[str, ...] = ("RLCD_MODEL_DIR",)
_ENGINE_CACHE: dict[Path, Any] = {}


def module_path() -> Path:
    """Locate sibling do-work/rlcd_decision.py inside this tool folder."""
    candidate = Path(__file__).resolve().parent.parent / "rlcd_decision.py"
    if candidate.exists():
        return candidate
    raise FileNotFoundError(f"canonical rlcd_decision module not found at {candidate}")


def _load_engine() -> Any:
    path = module_path().resolve()
    cached = _ENGINE_CACHE.get(path)
    if cached is not None:
        return cached
    spec = importlib.util.spec_from_file_location("check_an_action_rlcd_decision", path)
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
    """Offline calibrated ModernBERT/RLCD ONNX decider."""

    text_only = True

    def __init__(
        self,
        model: str = "",
        *,
        model_dir: str | Path | None = None,
        env_vars: Sequence[str] = DEFAULT_ENV_MODEL_DIRS,
    ):
        self.model = (model or "").strip() or DEFAULT_MODEL
        self.model_dir = model_dir
        self.env_vars = tuple(env_vars)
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
                env_vars=self.env_vars,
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


def create(spec_rest: str, config: Any = None, *, env_vars: Sequence[str] = DEFAULT_ENV_MODEL_DIRS) -> RLCDDecider:
    return RLCDDecider(spec_rest, env_vars=env_vars)
