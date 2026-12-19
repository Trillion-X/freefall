"""Serve a live-edit room page on 127.0.0.1 with CSRF token protection on POST /comment."""

from __future__ import annotations

from pathlib import Path
from typing import Callable

if __package__:
    from . import serve_page
    from .room_comments import keep_comment
    from .room_page import build
else:
    import sys
    _HERE = str(Path(__file__).resolve().parent)
    if _HERE not in sys.path:
        sys.path.insert(0, _HERE)
    import serve_page
    from room_comments import keep_comment
    from room_page import build


def serve(
    data_dir: str | Path,
    port: int = 8768,
    *,
    step_reader: Callable[[str | Path], list[dict]] | None = None,
    keep_fn: Callable[[str | Path, str], None] | None = None,
) -> None:
    def page(token: str) -> str:
        return build(data_dir, token, step_reader=step_reader)

    def comment(form: dict) -> tuple[int, str, str]:
        keep_comment(data_dir, form.get("text", ""), keep_fn=keep_fn)
        return 303, "", "/"

    serve_page.serve(page, {"/comment": comment}, port)
