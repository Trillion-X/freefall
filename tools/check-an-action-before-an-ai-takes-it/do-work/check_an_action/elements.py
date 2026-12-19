"""Pure platform and accessibility-element formatting helpers for action gating."""

from __future__ import annotations

import sys
from typing import Any

PLATFORMS = ("macos", "windows", "linux")
NAME_KEYS = ("title", "label", "placeholder", "help", "id")


def local_platform() -> str:
    """This computer's OS: windows when running on win32, else macos."""
    return "windows" if sys.platform == "win32" else "macos"


def resolve_platform(platform: str | None) -> str:
    if platform is None:
        return local_platform()
    if platform not in PLATFORMS:
        raise ValueError(f"unknown platform {platform!r}")
    return platform


def quote(text: str) -> str:
    """Double-quoted string with canonical escapes."""
    s = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")
    return f'"{s}"'


def element_name(el: dict[str, Any]) -> str:
    """The element's visible name: title, label, placeholder, help, then id."""
    for k in NAME_KEYS:
        v = el.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return ""


def element_role(el: dict[str, Any]) -> str:
    """AXButton -> button, AXTextField -> textfield."""
    r = str(el.get("role") or "")
    return (r[2:] if r.startswith("AX") else r).lower() or "element"


def element_describe(el: dict[str, Any]) -> str:
    """`button "Send"`; an unnamed element by its nearest named ancestor."""
    name = element_name(el)
    if name:
        return f"{element_role(el)} {quote(name[:80])}"
    ancestor = el.get("ancestor")
    if isinstance(ancestor, str) and ancestor.strip():
        return f"{element_role(el)} in {quote(ancestor.strip()[:80])}"
    return element_role(el)


def element_names(el: dict[str, Any]) -> list[str]:
    """Every name the element goes by, for the safety gate's name floor."""
    out = [v.strip() for k in NAME_KEYS if isinstance(v := el.get(k), str) and v.strip()]
    if not out and isinstance(a := el.get("ancestor"), str) and a.strip():
        out.append(a.strip())
    return out


def element_dialog(el: dict[str, Any]) -> str:
    """The title and text of the dialog, sheet or alert the element sits in, or ''."""
    d = el.get("dialog")
    return d.strip() if isinstance(d, str) else ""


def command_element(cmd: Any) -> dict[str, Any] | None:
    if isinstance(getattr(cmd, "verb", None), str) and cmd.verb.startswith("el_"):
        return cmd.args.get("element")
    return None


def element_text(cmd: Any) -> str:
    el = command_element(cmd)
    return element_describe(el) if el else ""


def describe_command(cmd: Any) -> str:
    what = element_text(cmd)
    return f"{cmd.raw} ({what})" if what else cmd.raw
