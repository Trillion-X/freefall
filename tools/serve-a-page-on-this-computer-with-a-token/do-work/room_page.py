"""HTML renderer for a live-edit room page with Live and History tabs."""

from __future__ import annotations

import html
from datetime import datetime
from pathlib import Path
from typing import Callable

if __package__:
    from .room_comments import read_comments
else:
    import sys
    _HERE = str(Path(__file__).resolve().parent)
    if _HERE not in sys.path:
        sys.path.insert(0, _HERE)
    from room_comments import read_comments

LIVE_COMMENTS = 5

STYLE = """
:root { color-scheme: light dark; --ink: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --bg: #fbfbfd; --accent: #0a64d8; }
@media (prefers-color-scheme: dark) { :root { --ink: #f5f5f7; --muted: #a1a1a6; --line: #3a3a3c; --bg: #1c1c1e; --accent: #4da3ff; } }
body { margin: 0; font: 15px/1.45 -apple-system, system-ui, sans-serif; color: var(--ink); background: var(--bg); }
main { max-width: 960px; margin: 0 auto; padding: 24px 16px; }
h1 { font-size: 20px; margin: 0 0 16px; }
h2 { font-size: 16px; margin: 20px 0 8px; }
nav { display: flex; gap: 8px; border-bottom: 1px solid var(--line); margin-bottom: 16px; }
nav button { font: inherit; background: none; border: 0; padding: 8px 12px; color: var(--muted); cursor: pointer; border-bottom: 2px solid transparent; }
nav button[aria-selected="true"] { color: var(--ink); border-bottom-color: var(--accent); }
section[hidden] { display: none; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; word-break: break-word; }
.refused { color: #c0392b; }
.card { border: 1px solid var(--line); border-radius: 10px; padding: 12px 14px; margin-bottom: 12px; }
.comment { border-left: 3px solid var(--accent); padding: 4px 10px; margin: 8px 0; }
form textarea { width: 100%; min-height: 72px; font: inherit; box-sizing: border-box; padding: 8px; color: var(--ink); background: var(--bg); border: 1px solid var(--line); border-radius: 8px; }
form button { margin-top: 8px; font: inherit; padding: 8px 14px; border-radius: 8px; border: 0; background: var(--accent); color: #fff; cursor: pointer; }
"""

SCRIPT = """
document.querySelectorAll('nav button').forEach(function (b) {
  b.addEventListener('click', function () {
    document.querySelectorAll('nav button').forEach(function (o) { o.setAttribute('aria-selected', o === b ? 'true' : 'false'); });
    document.querySelectorAll('section[data-tab]').forEach(function (s) { s.hidden = s.dataset.tab !== b.dataset.tab; });
  });
});
"""


def _when(at: str) -> str:
    try:
        return datetime.fromisoformat(at).astimezone().strftime("%I:%M:%S %p %Z")
    except ValueError:
        return at


def _esc(value) -> str:
    return html.escape("" if value is None else str(value))


def _point(point) -> str:
    return "" if point is None else f"{point[0]:g}, {point[1]:g}"


def _step_card(row: dict | None) -> str:
    if row is None:
        return '<div class="card">No step has run yet today.</div>'
    point = _point(row["point"]) or "no point (typing)"
    refused = f'<p class="refused">Refused: {_esc(row["error"])}</p>' if row["outcome"] == "refused" else ""
    reason = f"<p>Reason: {_esc(row['reason'])}</p>" if row.get("reason") else "<p>Reason: none was written with this step.</p>"
    return (
        '<div class="card">'
        f"<strong>{_esc(row['step'])}</strong>"
        f"<p>{_esc(row['agent'])} at {_esc(_when(row['at']))}, point {_esc(point)}, outcome {_esc(row['outcome'])}</p>"
        f"{reason}{refused}</div>"
    )


def _comments(rows: list[dict]) -> str:
    if not rows:
        return "<p>No comments today.</p>"
    return "".join(f'<div class="comment"><p>{_esc(row["text"])}</p><small>{_esc(_when(row["at"]))}</small></div>' for row in rows)


def _history_table(rows: list[dict]) -> str:
    if not rows:
        return "<p>No steps today.</p>"
    body = []
    for row in reversed(rows):
        cls = ' class="refused"' if row["outcome"] == "refused" else ""
        body.append(
            f"<tr><td>{_esc(_when(row['at']))}</td><td>{_esc(row['agent'])}</td><td>{_esc(row['step'])}</td>"
            f"<td>{_esc(_point(row['point']))}</td><td>{_esc(row.get('reason'))}</td>"
            f"<td{cls}>{_esc(row['outcome'])}</td><td>{_esc(row['error'])}</td></tr>"
        )
    return (
        "<table><thead><tr><th>Time</th><th>AI</th><th>Step</th><th>Point</th><th>Reason</th><th>Outcome</th>"
        f"<th>Refusal</th></tr></thead><tbody>{''.join(body)}</tbody></table>"
    )


def _comment_box(token: str | None, serve_hint: str = "start the local room server") -> str:
    if token is None:
        return f"<p>Start the room ({_esc(serve_hint)}) to leave a comment here.</p>"
    return (
        '<form method="post" action="/comment">'
        f'<input type="hidden" name="token" value="{_esc(token)}">'
        '<label for="comment-text">Comment on the live edit</label>'
        '<textarea id="comment-text" name="text" required maxlength="2000"></textarea>'
        '<button type="submit">Keep comment</button></form>'
    )


def build(
    data_dir: str | Path,
    token: str | None = None,
    *,
    steps: list[dict] | None = None,
    step_reader: Callable[[str | Path], list[dict]] | None = None,
    comments: list[dict] | None = None,
    serve_hint: str = "start the local room server",
) -> str:
    step_rows = steps if steps is not None else (step_reader(data_dir) if step_reader is not None else [])
    comment_rows = comments if comments is not None else read_comments(data_dir)
    day = datetime.now().astimezone().strftime("%A %d %B %Y")
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Live edit room</title><style>{STYLE}</style></head>
<body><main>
<h1>Live edit room, {_esc(day)}</h1>
<nav role="tablist">
<button role="tab" type="button" data-tab="live" aria-selected="true" aria-controls="live">Live</button>
<button role="tab" type="button" data-tab="history" aria-selected="false" aria-controls="history">History</button>
</nav>
<section id="live" data-tab="live" role="tabpanel">
<h2>Newest step</h2>
{_step_card(step_rows[-1] if step_rows else None)}
<h2>Newest comments</h2>
{_comments(comment_rows[-LIVE_COMMENTS:])}
<h2>Your comment</h2>
{_comment_box(token, serve_hint=serve_hint)}
</section>
<section id="history" data-tab="history" role="tabpanel" hidden>
<h2>Every step today ({len(step_rows)})</h2>
{_history_table(step_rows)}
<h2>Every comment today ({len(comment_rows)})</h2>
{_comments(comment_rows)}
</section>
</main><script>{SCRIPT}</script></body></html>
"""


def render(
    data_dir: str | Path,
    *,
    step_reader: Callable[[str | Path], list[dict]] | None = None,
    serve_hint: str = "start the local room server",
) -> Path:
    """Write the static page without comment box to data_dir/room/index.html and return its path."""
    folder = Path(data_dir).expanduser() / "room"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    target = folder / "index.html"
    target.write_text(build(data_dir, step_reader=step_reader, serve_hint=serve_hint), encoding="utf-8")
    return target
