"""Each vendor's facts, read once at start from src/freefall/vendors.json. Code names no vendor: a planner or a speech
backend reads its row here (module, label, warm, model_optional, keyless)."""

from __future__ import annotations

import json
from importlib.resources import files

TABLE: dict[str, dict] = json.loads(files("freefall").joinpath("vendors.json").read_text(encoding="utf-8"))["vendors"]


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


def planner_modules() -> dict[str, str]:
    """alias -> module name in freefall.providers, for every row that has one (the old VENDORS dict)."""
    return {name: r["module"] for name, r in TABLE.items() if "module" in r}
