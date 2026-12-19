"""Thin glue loading canonical configuration from tools/settings."""

from __future__ import annotations

import sys
from pathlib import Path

from ._budag import load_tool_file
from . import redact as _redact
from . import vendors as _vendors

_mod = load_tool_file(
    "settings",
    "do-work/config.py",
    alias=__name__,
    voice_turn_cache_key="settings_config",
)


def _keep_local(cfg):
    from .safety import egress

    return egress.keep_local(cfg)


_CWD_CONFIG = Path("xdive.toml")
_CONFIG_PATHS = [Path.home() / ".config" / "xdive" / "config.toml", _CWD_CONFIG]
_mod.configure(
    env_prefixes=("XDIVE",),
    extra_env_map={
        "XDIVE_RING_SIZE": "ring_size",
        "XDIVE_FRAMES_PER_TURN": "frames_per_turn",
    },
    cwd_config=_CWD_CONFIG,
    config_paths=_CONFIG_PATHS,
    default_data_dir=lambda: str(Path.home() / ".xdive"),
    default_live_provider=_vendors.live_default(),
    default_key_envs=_vendors.key_env_table(),
    default_base_urls=_vendors.base_url_table(),
    remember_env=_redact.remember_env,
    keep_local=_keep_local,
    cleartext_env_names=("XDIVE_ALLOW_CLEARTEXT_BASE_URL",),
)
_mod.CWD_CONFIG = _CWD_CONFIG
_mod.CONFIG_PATHS = _CONFIG_PATHS
_mod.DEFAULT_KEY_ENVS = _vendors.key_env_table()
_mod.DEFAULT_BASE_URLS = _vendors.base_url_table()

_orig_load_config = _mod.load_config
_orig_persist_bool = _mod.persist_config_bool


def _wrapped_load_config(*args, **kwargs):
    _mod._HOST["config_paths"] = list(_mod.CONFIG_PATHS)
    _mod._HOST["cwd_config"] = _mod.CWD_CONFIG
    return _orig_load_config(*args, **kwargs)


def _wrapped_persist_bool(*args, **kwargs):
    _mod._HOST["config_paths"] = list(_mod.CONFIG_PATHS)
    _mod._HOST["cwd_config"] = _mod.CWD_CONFIG
    return _orig_persist_bool(*args, **kwargs)


_mod.load_config = _wrapped_load_config
_mod.persist_config_bool = _wrapped_persist_bool
sys.modules[__name__] = _mod
