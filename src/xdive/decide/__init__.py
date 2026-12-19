"""Thin glue loading canonical tools/check-an-action-before-an-ai-takes-it deciders into xdive.decide.

All decision contracts, heuristic/RLCD/structured/remote deciders, and registry
logic live in tools/check-an-action-before-an-ai-takes-it/do-work/check_an_action/.
This file binds xdive's Config, ConfigError, provider factory, wake words, and env var names.
"""

from __future__ import annotations

import importlib
import sys

from ..config import Config, ConfigError, split_spec
from ..providers import get_provider, instantiate
from ..tools_root import root as _tools_root

_TOOL_DO_WORK = str(_tools_root() / "check-an-action-before-an-ai-takes-it" / "do-work")
if _TOOL_DO_WORK not in sys.path:
    sys.path.insert(0, _TOOL_DO_WORK)

import check_an_action as _pkg  # noqa: E402

_XDIVE_WAKE_WORDS = ("freefall", "xdive")
_orig_imperative = _pkg.local.imperative
_BaseLocalDecider = _pkg.local.LocalDecider


def _xdive_imperative(text: str, extra_wake_words=_XDIVE_WAKE_WORDS) -> bool:
    return _orig_imperative(text, extra_wake_words=extra_wake_words)


class _XdiveLocalDecider(_BaseLocalDecider):
    def __init__(self, extra_wake_words=_XDIVE_WAKE_WORDS):
        super().__init__(extra_wake_words=extra_wake_words)


_pkg.local.imperative = _xdive_imperative  # type: ignore[assignment]
_pkg.local.LocalDecider = _XdiveLocalDecider  # type: ignore[misc]
_pkg.LocalDecider = _XdiveLocalDecider  # type: ignore[misc]

_ENV_RLCD = ("XDIVE_RLCD_MODEL_DIR", "FREEFALL_RLCD_MODEL_DIR", "RLCD_MODEL_DIR")
_pkg.rlcd._ENV_MODEL_DIRS = _ENV_RLCD  # type: ignore[attr-defined]

# Bind xdive defaults onto create() factories so instantiate(module, "Decider", rest, config)
# calls every backend with 2 positional args (preserving monkeypatch lambdas in tests).
_orig_fake_create = _pkg.fake.create
_orig_rlcd_create = _pkg.rlcd.create
_orig_structured_create = _pkg.structured.create


def _xdive_fake_create(spec_rest: str, config=None):
    return _orig_fake_create(
        spec_rest,
        config,
        answers_env=("FREEFALL_FAKE_ANSWERS", "DECIDER_FAKE_ANSWERS"),
        delay_env=("FREEFALL_FAKE_DECIDE_MS", "DECIDER_FAKE_DECIDE_MS"),
    )


def _xdive_rlcd_create(spec_rest: str, config=None):
    return _orig_rlcd_create(spec_rest, config, env_vars=_ENV_RLCD)


def _xdive_structured_create(spec_rest: str, config=None):
    return _orig_structured_create(spec_rest, config, provider_factory=get_provider)


_pkg.fake.create = _xdive_fake_create  # type: ignore[assignment]
_pkg.rlcd.create = _xdive_rlcd_create  # type: ignore[assignment]
_pkg.structured.create = _xdive_structured_create  # type: ignore[assignment]

_SUBMODULES = (
    "base",
    "fake",
    "gemini_decisions",
    "jev",
    "local",
    "nemotron",
    "openai_decisions",
    "rlcd",
    "structured",
)

for _name in _SUBMODULES:
    _mod = getattr(_pkg, _name)
    globals()[_name] = _mod
    sys.modules[f"{__name__}.{_name}"] = _mod

Answer = _pkg.base.Answer
Decider = _pkg.base.Decider
Question = _pkg.base.Question
DECIDERS = _pkg.registry.DECIDERS

__all__ = ["get_decider", "Answer", "Decider", "Question", "DECIDERS"]


def get_decider(spec: str, config: Config | None = None) -> Decider:
    config = config or Config()
    kind, rest = split_spec(spec)
    mod_name = DECIDERS.get(kind)
    if mod_name is None:
        raise ConfigError(f"unknown decider {kind!r}; known: {', '.join(sorted(DECIDERS))}")
    try:
        module = importlib.import_module(f"{__name__}.{mod_name}")
    except ModuleNotFoundError as exc:
        raise ConfigError(f"decider {kind!r} is not available in this build ({exc.name})") from exc
    return instantiate(module, "Decider", rest, config)
