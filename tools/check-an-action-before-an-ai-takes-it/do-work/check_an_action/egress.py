"""Which providers and deciders a caller may pick (egress allow-listing).

A caller can name a provider, decider, or live provider for a task, choosing
where screen frames and microphone audio go. Check every requested spec against
the user's configuration instead of trusting the caller:

- the spec the runtime itself runs with (`provider`, `decider`, `live_provider`);
- specs explicitly listed in `allowed_providers` / `allowed_deciders`
  (an entry without a model allows any model of that vendor; `*` opts out);
- local specs that send nothing off this computer: offline deciders, scripted
  `fake` provider, and self-hosted servers whose configured URL is loopback.

Anything else is refused with a ValueError explaining what is allowed.
"""

from __future__ import annotations

from typing import Any, Callable
from urllib.parse import urlsplit

from ._http import is_loopback, split_spec

# Deciders that never call out: the offline keyword check, the local ONNX RLCD decider, and the test fake.
OFFLINE_DECIDERS = frozenset({"local", "heuristic", "none", "fake", "rlcd"})
# Providers that replay a script and send nothing anywhere.
OFFLINE_PROVIDERS = frozenset({"fake"})
# Vendors that talk to a server the user runs: local only when its configured address is loopback.
SELF_HOSTED = frozenset({"openai-compatible", "ollama", "lmstudio", "vllm", "nemotron"})
# Speech-to-text that sends no audio anywhere: the scripted fake, and "off".
OFFLINE_STT = frozenset({"fake", "off"})
LOCAL_STT_VENDORS = frozenset({"whisper-local", "local"})


def _loopback_server(cfg: Any, vendor: str) -> bool:
    try:
        url = cfg.base_url(vendor)
    except ValueError:
        return False
    if not url and vendor == "nemotron":
        url = "http://127.0.0.1:8000/v1"  # nemotron.py's default
    return is_loopback(urlsplit(url).hostname)


def is_local(kind: str, spec: str, cfg: Any) -> bool:
    """True when `spec` keeps everything on this computer."""
    vendor, rest = split_spec(spec)
    if kind == "decider":
        if vendor in OFFLINE_DECIDERS:
            return True
        if vendor == "structured":  # structured:<provider spec>
            return bool(rest) and is_local("provider", rest, cfg)
        return vendor in SELF_HOSTED and _loopback_server(cfg, vendor)
    if vendor in OFFLINE_PROVIDERS:
        return True
    return vendor in SELF_HOSTED and _loopback_server(cfg, vendor)


def stt_is_local(
    spec: str,
    cfg: Any,
    *,
    is_local_speech: Callable[[str], bool] | None = None,
    local_vendors: frozenset[str] = LOCAL_STT_VENDORS,
) -> bool:
    """True when speech-to-text `spec` keeps the voice on this computer."""
    vendor, _ = split_spec(spec)
    if vendor in OFFLINE_STT or vendor in local_vendors:
        return True
    if is_local_speech is not None and is_local_speech(spec):
        return True
    return vendor == "openai-compatible" and _loopback_server(cfg, vendor)


def keep_local(
    cfg: Any,
    *,
    is_local_speech: Callable[[str], bool] | None = None,
    local_vendors: frozenset[str] = LOCAL_STT_VENDORS,
) -> list[str]:
    """A planner on this computer keeps every job on it.

    With Ollama, LM Studio, vLLM or another loopback server as the planner,
    hosted default deciders and hosted default speech-to-text are not used
    just because a key is in the environment. The safety check falls back to
    the offline 'local' checker, and push to talk is off until a local speech
    model is picked. Jobs the user explicitly named (`cfg.named`) keep what
    they named. Mutates `cfg`; returns plain-word notes of what changed.
    """
    if not is_local("provider", cfg.provider, cfg):
        return []
    return keep_unnamed_local(
        cfg,
        f"your model {cfg.provider} runs on this computer",
        "Settings > Voice, or --stt parakeet:v3",
        is_local_speech=is_local_speech,
        local_vendors=local_vendors,
    )


def keep_unnamed_local(
    cfg: Any,
    why: str,
    voice_hint: str = "--stt parakeet:v3",
    *,
    is_local_speech: Callable[[str], bool] | None = None,
    local_vendors: frozenset[str] = LOCAL_STT_VENDORS,
) -> list[str]:
    """Keep unnamed safety check and speech-to-text on this computer."""
    notes = []
    if "decider" not in cfg.named and not is_local("decider", cfg.decider, cfg):
        notes.append(
            f"{why}, so the safety check uses the offline 'local' "
            f"checker instead of {cfg.decider} (set decider to choose a hosted one)"
        )
        cfg.decider = "local"
    if "stt" not in cfg.named and not stt_is_local(
        cfg.stt, cfg, is_local_speech=is_local_speech, local_vendors=local_vendors
    ):
        notes.append(
            f"{why}, so push to talk does not send your voice to "
            f"{cfg.stt}: pick a speech model on this computer ({voice_hint}), "
            "or set stt to choose a hosted one"
        )
        cfg.stt = "off"
    return notes


def _same(spec: str, allowed: str) -> bool:
    if allowed.strip() == "*":
        return True
    vendor, rest = split_spec(spec)
    a_vendor, a_rest = split_spec(allowed)
    if not a_vendor or vendor != a_vendor:
        return False
    return not a_rest or rest == a_rest


def configured(kind: str, cfg: Any) -> list[str]:
    """The specs the user chose for `kind`: provider, decider or live provider."""
    if kind == "decider":
        return [cfg.decider, *cfg.allowed_deciders]
    if kind == "live provider":
        return [cfg.live_provider, *cfg.allowed_providers]
    return [cfg.provider, *cfg.allowed_providers]


def check(kind: str, spec: object, cfg: Any) -> str:
    """`spec` if the user configured it or it is local, else ValueError."""
    if not isinstance(spec, str) or not spec.strip() or len(spec) > 256:
        raise ValueError(f"invalid {kind}")
    spec = spec.strip()
    allowed = [s for s in configured(kind, cfg) if isinstance(s, str) and s.strip()]
    if any(_same(spec, a) for a in allowed) or is_local(kind, spec, cfg):
        return spec
    setting = "allowed_deciders" if kind == "decider" else "allowed_providers"
    raise ValueError(
        f"{kind} {spec!r} is not allowed: a caller can choose only {', '.join(repr(a) for a in allowed)}"
        f" (add others to {setting} in your config) or one that stays on this computer"
    )
