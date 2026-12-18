"""The live edit room page: one HTML file, written from the step rows and the comment rows of the day.

Two tabs. Live shows the newest step with its outcome and its refusal text, and the newest comments. History shows
every step of the day, newest first, and every comment. Nothing here writes rows: comments are kept by keep_comment.
"""

from __future__ import annotations

import html
from datetime import datetime
from pathlib import Path

from .comments import read_comments
from .steps import StepLog

LIVE_COMMENTS = 5

STYLE = """
:root { color-scheme: light dark; --ink: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --bg: #fbfbfd; --accent: #0a64d8; }
@media (prefers-color-scheme: dark) { :root { --ink: #f5f5f7; --muted: #a1a1a6; --line: #3a3a3c; --bg: #1c1c1e; --accent: #4da3ff; } }
body { margin: 0; font: 15px/1.45 -apple-system, system-ui, sans-serif; color: var(--ink); background: var(--bg); }
main { max-width: 960px; margin: 0 auto; padding: 24px 16px; }
h1 { font-size: 20px; margin: 0 0 16px; }
nav { display: flex; gap: 8px; border-bottom: 1px solid var(--line); margin-bottom: 16px; }
nav button { font: inherit; background: none; border: 0; padding: 8px 12px; color: var(--muted); cursor: pointer; border-bottom: 2px solid transparent; }
nav button[aria-selected="true"] { color: var(--ink); border-bottom-color: var(--accent); }
section[hidden] { display: none; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; word-break: break-word; }
.refused { color: #c0392b; }
.card { border: 1px solid var(--line); border-radius: 10px; padding: 12px 14px; margin-bottom: 12px; }
.comment { border-left: 3px solid var(--accent); padding: 4px 10px; margin: 8px 0; }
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


def _step_card(row: dict | None) -> str:
    if row is None:
        return '<div class="card">No step has run yet today.</div>'
    point = "no point (typing)" if row["point"] is None else f"{row['point'][0]:g}, {row['point'][1]:g}"
    refused = f'<p class="refused">Refused: {_esc(row["error"])}</p>' if row["outcome"] == "refused" else ""
    return (
        '<div class="card">'
        f"<strong>{_esc(row['step'])}</strong>"
        f"<p>{_esc(row['agent'])} at {_esc(_when(row['at']))}, point {_esc(point)}, outcome {_esc(row['outcome'])}</p>"
        f"{refused}</div>"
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
        point = "" if row["point"] is None else f"{row['point'][0]:g}, {row['point'][1]:g}"
        cls = ' class="refused"' if row["outcome"] == "refused" else ""
        body.append(
            f"<tr><td>{_esc(_when(row['at']))}</td><td>{_esc(row['agent'])}</td><td>{_esc(row['step'])}</td>"
            f"<td>{_esc(point)}</td><td{cls}>{_esc(row['outcome'])}</td><td>{_esc(row['error'])}</td></tr>"
        )
    return (
        "<table><thead><tr><th>Time</th><th>AI</th><th>Step</th><th>Point</th><th>Outcome</th><th>Refusal</th></tr></thead>"
        f"<tbody>{''.join(body)}</tbody></table>"
    )


def render(data_dir: str | Path) -> Path:
    steps = StepLog(data_dir).read()
    comments = read_comments(data_dir)
    day = datetime.now().astimezone().strftime("%A %d %B %Y")
    page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Live edit room</title><style>{STYLE}</style></head>
<body><main>
<h1>Live edit room, {_esc(day)}</h1>
<nav role="tablist">
<button role="tab" type="button" data-tab="live" aria-selected="true" aria-controls="live">Live</button>
<button role="tab" type="button" data-tab="history" aria-selected="false" aria-controls="history">History</button>
</nav>
<section id="live" data-tab="live" role="tabpanel">
<div class="card"><strong>Newest step</strong></div>
{_step_card(steps[-1] if steps else None)}
<h2 style="font-size:16px">Newest comments</h2>
{_comments(comments[-LIVE_COMMENTS:])}
</section>
<section id="history" data-tab="history" role="tabpanel" hidden>
<h2 style="font-size:16px">Every step today ({len(steps)})</h2>
{_history_table(steps)}
<h2 style="font-size:16px">Every comment today ({len(comments)})</h2>
{_comments(comments)}
</section>
</main><script>{SCRIPT}</script></body></html>
"""
    folder = Path(data_dir).expanduser() / "room"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    target = folder / "index.html"
    target.write_text(page, encoding="utf-8")
    return target
