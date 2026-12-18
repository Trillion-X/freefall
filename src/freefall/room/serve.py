"""The live edit room's server: the page server tool (tools/serve-a-page-on-this-computer-with-a-token) serves the page
and the comment route; this module names the room's page and its comment route only."""

from __future__ import annotations

import importlib.util
from pathlib import Path

from .. import tools_root
from .comments import keep_comment
from .page import build

TOOL = "serve-a-page-on-this-computer-with-a-token"


def _page_server():
    path = tools_root.root() / TOOL / "do-work" / "serve_page.py"
    spec = importlib.util.spec_from_file_location("freefall_tool_serve_page", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _comment(form: dict) -> tuple[int, str, str]:
    keep_comment(form.get("data_dir"), form.get("text", ""))
    return 303, "", "/"


def serve(data_dir, port: int = 8768) -> None:
    def page(token: str) -> str:
        return build(data_dir, token)

    def comment(form: dict) -> tuple[int, str, str]:
        return _comment({**form, "data_dir": data_dir})

    _page_server().serve(page, {"/comment": comment}, port)
