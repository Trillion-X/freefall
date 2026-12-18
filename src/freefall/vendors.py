"""Each vendor's facts, read once at start from src/freefall/vendors.json. Code names no vendor: a planner or a speech
backend reads its row here (module, label, warm, model_optional, keyless)."""

from __future__ import annotations

import json
from importlib.resources import files

_DOC: dict = json.loads(files("freefall").joinpath("vendors.json").read_text(encoding="utf-8"))
TABLE: dict[str, dict] = _DOC["vendors"]


def row(vendor: str) -> dict:
    return TABLE.get(vendor, {})


def label(vendor: str) -> str:
    """The name messages show; the vendor's own name when its row has no label (the old fallback)."""
    return row(vendor).get("label", vendor)


def warm(vendor: str) -> bool:
    """True when starting the planner before the first request helps this vendor (a local app-server)."""
    return row(vendor).get("warm") is True


def model_optional(vendor: str) -> bool:
    return row(vendor).get("model_optional") is True


def keyless(vendor: str) -> bool:
    """True when speech for this vendor needs no key (a local OpenAI-compatible server)."""
    return row(vendor).get("keyless") is True


def key_env_table() -> dict[str, list[str]]:
    """vendor -> env var names tried in order for its key (the old DEFAULT_KEY_ENVS)."""
    return {name: list(r["key_env"]) for name, r in TABLE.items() if "key_env" in r}


def base_url_table() -> dict[str, str]:
    """vendor -> default endpoint (the old DEFAULT_BASE_URLS)."""
    return {name: r["base_url"] for name, r in TABLE.items() if "base_url" in r}


def key_vendor_of(vendor: str) -> str | None:
    """The vendor whose key this alias uses; None when it needs none. No row: the alias is its own key vendor."""
    r = row(vendor)
    return r["key_vendor"] if "key_vendor" in r else vendor


def cli_key_env_table() -> dict[str, str]:
    """vendor -> the one env var the app and CLI name for its key (the old KEY_ENV_FOR)."""
    return {name: r["key_env"][0] for name, r in TABLE.items() if r.get("cli_key") and "key_env" in r}


def ping_table() -> dict[str, str]:
    """vendor -> the model spec a doctor ping uses (the old DEFAULT_PING_MODELS)."""
    return {name: r["ping_model"] for name, r in TABLE.items() if "ping_model" in r}


def app_name_table() -> dict[str, str]:
    """name the Freefall app uses -> vendor (the old APP_PROVIDERS)."""
    return {name: vendor for vendor, r in TABLE.items() for name in r.get("app_names", [])}


def live_modules() -> dict[str, str]:
    """alias -> live backend module in freefall.live (the old LIVE_VENDORS)."""
    return {name: r["live"] for name, r in TABLE.items() if "live" in r}


def live_default_model() -> str:
    """The Live model used when none is named: the `live_default_model` of the one row that has it."""
    rows = [(name, r["live_default_model"]) for name, r in TABLE.items() if "live_default_model" in r]
    if len(rows) != 1:
        raise ValueError(f"vendors.json must name exactly one live default model, found {len(rows)}")
    return rows[0][1]


def live_default() -> str:
    """The Live spec (alias:model) used when none is named, e.g. gemini-live:gemini-live-1."""
    alias = next(name for name, r in TABLE.items() if "live_default_model" in r)
    return f"{alias}:{live_default_model()}"


def catalog_vendors() -> tuple[str, ...]:
    """Vendors with a public model list (the old CATALOG_VENDORS)."""
    return tuple(name for name, r in TABLE.items() if r.get("catalog") is True)


def agent_cli_rows() -> list[dict]:
    """The agent CLIs' sign-in checks (the old CLIS list in accounts.py), as data."""
    return [dict(r) for r in _DOC["agent_clis"]]


def planner_modules() -> dict[str, str]:
    """alias -> module name in freefall.providers, for every row that has one (the old VENDORS dict)."""
    return {name: r["module"] for name, r in TABLE.items() if "module" in r}
