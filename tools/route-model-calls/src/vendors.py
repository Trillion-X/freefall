"""Each vendor's facts, read once at start from read-data/vendors.json.

Code names no vendor: planners, speech backends, live backends, and CLI account checks
all read their metadata rows from `read-data/vendors.json` (or a host-configured path).
"""

from __future__ import annotations

import json
from pathlib import Path

_DEFAULT_VENDORS_PATH = Path(__file__).resolve().parents[1] / "read-data" / "vendors.json"
_DOC: dict = json.loads(_DEFAULT_VENDORS_PATH.read_text(encoding="utf-8"))
TABLE: dict[str, dict] = _DOC["vendors"]


def configure_vendors_file(path: str | Path) -> None:
    """Reload vendor facts from a caller-supplied JSON file."""
    global _DOC, TABLE
    _DOC = json.loads(Path(path).read_text(encoding="utf-8"))
    TABLE = _DOC["vendors"]


def row(vendor: str) -> dict:
    return TABLE.get(vendor, {})


def label(vendor: str) -> str:
    return row(vendor).get("label", vendor)


def warm(vendor: str) -> bool:
    return row(vendor).get("warm") is True


def model_optional(vendor: str) -> bool:
    return row(vendor).get("model_optional") is True


def keyless(vendor: str) -> bool:
    return row(vendor).get("keyless") is True


def key_env_table() -> dict[str, list[str]]:
    return {name: list(r["key_env"]) for name, r in TABLE.items() if "key_env" in r}


def base_url_table() -> dict[str, str]:
    return {name: r["base_url"] for name, r in TABLE.items() if "base_url" in r}


def key_vendor_of(vendor: str) -> str | None:
    r = row(vendor)
    return r["key_vendor"] if "key_vendor" in r else vendor


def cli_key_env_table() -> dict[str, str]:
    return {name: r["key_env"][0] for name, r in TABLE.items() if r.get("cli_key") and "key_env" in r}


def ping_table() -> dict[str, str]:
    return {name: r["ping_model"] for name, r in TABLE.items() if "ping_model" in r}


def app_name_table() -> dict[str, str]:
    return {name: vendor for vendor, r in TABLE.items() for name in r.get("app_names", [])}


def live_modules() -> dict[str, str]:
    return {name: r["live"] for name, r in TABLE.items() if "live" in r}


def live_default_model() -> str:
    rows = [(name, r["live_default_model"]) for name, r in TABLE.items() if "live_default_model" in r]
    if len(rows) != 1:
        raise ValueError(f"vendors.json must name exactly one live default model, found {len(rows)}")
    return rows[0][1]


def live_default() -> str:
    alias = next(name for name, r in TABLE.items() if "live_default_model" in r)
    return f"{alias}:{live_default_model()}"


def catalog_vendors() -> tuple[str, ...]:
    return tuple(name for name, r in TABLE.items() if r.get("catalog") is True)


def agent_cli_rows() -> list[dict]:
    return [dict(r) for r in _DOC["agent_clis"]]


def planner_modules() -> dict[str, str]:
    return {name: r["module"] for name, r in TABLE.items() if "module" in r}
