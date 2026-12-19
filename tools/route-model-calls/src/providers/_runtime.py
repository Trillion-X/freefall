"""Host runtime hooks for canonical model provider adapters.

Provides standalone, brand-free defaults so every provider adapter in
`tools/route-model-calls/src/providers/` works out of the box without any host
application dependency. A host application may call `configure(...)` once on
startup to bind its own redaction, key normalization, command quoting, app
identity, or environment variable aliases.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path
from typing import Any, Callable
from urllib.parse import urlsplit

_SRC_DIR = str(Path(__file__).resolve().parents[1])
if _SRC_DIR not in sys.path:
    sys.path.insert(0, _SRC_DIR)

from loopback import is_loopback as _default_is_loopback  # noqa: E402
from redact import redact as _default_redact  # noqa: E402
from redact import redact_provider_text as _default_redact_provider_text  # noqa: E402

PIXELS = "pixels"
NORM1000 = "norm1000"
MAX_TYPE_CHARS = 2_000
MAX_WAIT_MS = 10_000


def _default_quote(text: str) -> str:
    s = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")
    return f'"{s}"'


def _default_model_space(model: str) -> str:
    lowered = model.lower()
    name = lowered.rsplit("/", 1)[-1]
    if re.match(r"(?:qwen3-vl|qwen3\.5|holo-?3(?:\.\d+)?)(?:$|[:-])", name):
        return NORM1000
    return NORM1000 if "gemini" in lowered else PIXELS


def _default_ws_proxy(url: str) -> bool | None:
    return None if is_loopback(urlsplit(url).hostname) else True


def _default_normalize_key(name: str) -> str:
    key = name.strip().lower()
    aliases = {
        "return": "enter",
        "esc": "escape",
        "del": "delete",
        "bs": "backspace",
        "ctl": "ctrl",
        "control": "ctrl",
        "command": "cmd",
        "meta": "cmd",
        "super": "cmd",
        "option": "alt",
        "opt": "alt",
    }
    return aliases.get(key, key)


_STATE: dict[str, Any] = {
    "app_name": "the app",
    "client_name": "model-client",
    "client_title": "Model Client",
    "client_version": "0.1.0",
    "service_name": "model-client",
    "user_agent": "model-client/0.1",
    "config_hint": "in the app settings or config.toml",
    "default_data_dir": Path.home() / ".model-client",
    "cache_key_prefix": "model-cache",
    "openrouter_title": "",
    "codex_tool_name": "agent_commands",
    "demo_script": (
        'wait 200\n'
        'click 200 200\n'
        'type "hello"\n'
        'done "finished the scripted demo"\n'
    ),
    "codex_bin_envs": ("MODEL_CODEX_BIN",),
    "fake_script_envs": ("MODEL_FAKE_SCRIPT_FILE",),
    "fake_ttft_envs": ("MODEL_FAKE_TTFT_MS",),
    "fake_chunk_envs": ("MODEL_FAKE_CHUNK_MS",),
    "fake_unreliable_envs": ("MODEL_FAKE_UNRELIABLE",),
    "is_loopback": _default_is_loopback,
    "redact": _default_redact,
    "redact_provider_text": _default_redact_provider_text,
    "ws_proxy": _default_ws_proxy,
    "quote": _default_quote,
    "model_space": _default_model_space,
    "normalize_key": _default_normalize_key,
    "norm1000": NORM1000,
    "max_type_chars": MAX_TYPE_CHARS,
    "max_wait_ms": MAX_WAIT_MS,
}


def configure(**kwargs: Any) -> None:
    """Override host-specific hooks or brand metadata."""
    for key, value in kwargs.items():
        if key not in _STATE:
            raise KeyError(f"unknown provider runtime hook: {key!r}")
        _STATE[key] = value


def get(key: str) -> Any:
    return _STATE[key]


def env_first(keys_hook: str, env: dict[str, str] | None = None) -> tuple[str, str | None]:
    """Return (matched_env_name, value) for the first non-empty env var in hook."""
    source = os.environ if env is None else env
    names: tuple[str, ...] = tuple(_STATE[keys_hook])
    for name in names:
        val = source.get(name)
        if val is not None and val != "":
            return name, val
    return names[0], None


def is_loopback(host: str | None) -> bool:
    fn: Callable[[str | None], bool] = _STATE["is_loopback"]
    return fn(host)


def redact(text: str, extra: tuple[str, ...] | list[str] = ()) -> str:
    fn: Callable[..., str] = _STATE["redact"]
    return fn(text, extra) if extra else fn(text)


def redact_provider_text(text: str, extra: tuple[str, ...] | list[str] = ()) -> str:
    fn: Callable[..., str] = _STATE["redact_provider_text"]
    return fn(text, extra) if extra else fn(text)


def ws_proxy(url: str) -> bool | None:
    fn: Callable[[str], bool | None] = _STATE["ws_proxy"]
    return fn(url)


def quote(text: str) -> str:
    fn: Callable[[str], str] = _STATE["quote"]
    return fn(text)


def model_space(model: str) -> str:
    fn: Callable[[str], str] = _STATE["model_space"]
    return fn(model)


def normalize_key(name: str) -> str:
    fn: Callable[[str], str] = _STATE["normalize_key"]
    return fn(name)
