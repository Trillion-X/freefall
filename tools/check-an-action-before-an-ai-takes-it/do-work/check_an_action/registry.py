"""Decider registry.

Specs:
  local                          offline heuristics (default, no network)
  openai:gpt-6-luna              OpenAI Decisions API
  gemini-decision[:<model>]      Google Gemini Decisions API (gemini-decision-2
                                 by default, or gemini-decision-1); also
                                 spelled gemini:gemini-decision-2
  structured:<provider spec>     JSON answers from any provider
  jev[:<model>]                  TypeSafe Jev (optional)
  jev:openrouter:<model>         Jev through OpenRouter's Decisions API
  nemotron[:<model>]             NVIDIA Nemotron 3.5 Decision on your own
                                 vLLM or SGLang server (text only, no key)
  rlcd[:<repo-or-path>]          Local non-autoregressive RLCD-ModernBERT ONNX
                                 decider (CPU, calibrated, offline, fail-closed)
"""

from __future__ import annotations

import importlib
from typing import Any, Callable, Sequence

from ._http import split_spec
from .base import Answer, Decider, Question

__all__ = ["get_decider", "Answer", "Decider", "Question", "DECIDERS"]

DECIDERS: dict[str, str] = {
    "local": "local",
    "heuristic": "local",
    "none": "local",
    "fake": "fake",
    "openai": "openai_decisions",
    "openai-decisions": "openai_decisions",
    "decisions": "openai_decisions",
    "gemini-decision": "gemini_decisions",
    "gemini": "gemini_decisions",
    "structured": "structured",
    "jev": "jev",
    "typesafe": "jev",
    "nemotron": "nemotron",
    "rlcd": "rlcd",
}


def get_decider(
    spec: str,
    config: Any = None,
    *,
    provider_factory: Callable[[str, Any], Any] | None = None,
    fake_answers_env: Sequence[str] | None = None,
    fake_delay_env: Sequence[str] | None = None,
    rlcd_env_vars: Sequence[str] | None = None,
    error_cls: type[Exception] = ValueError,
) -> Decider:
    kind, rest = split_spec(spec)
    mod_name = DECIDERS.get(kind)
    if mod_name is None:
        raise error_cls(f"unknown decider {kind!r}; known: {', '.join(sorted(DECIDERS))}")
    try:
        module = importlib.import_module(f"{__package__}.{mod_name}")
    except ModuleNotFoundError as exc:
        raise error_cls(f"decider {kind!r} is not available in this build ({exc.name})") from exc
    if mod_name == "structured":
        return module.create(rest, config, provider_factory=provider_factory)
    if mod_name == "fake" and (fake_answers_env is not None or fake_delay_env is not None):
        kw: dict[str, Any] = {}
        if fake_answers_env is not None:
            kw["answers_env"] = fake_answers_env
        if fake_delay_env is not None:
            kw["delay_env"] = fake_delay_env
        return module.create(rest, config, **kw)
    if mod_name == "rlcd" and rlcd_env_vars is not None:
        return module.create(rest, config, env_vars=rlcd_env_vars)
    return module.create(rest, config)
