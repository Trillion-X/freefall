"""Loopback-only HTTP server serving live job watch pages and JSON event streams."""

from __future__ import annotations

import json
import os
import re
import threading
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import parse_qs, urlparse

if __package__:
    from .watch_page import PAGE
else:
    import sys
    _HERE = str(Path(__file__).resolve().parent)
    if _HERE not in sys.path:
        sys.path.insert(0, _HERE)
    from watch_page import PAGE

DEFAULT_PORT = 8797
PORT_ENV = "WATCH_PORT"
JOB = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")


def _default_progress_on(data_dir: Path) -> bool:
    row = Path(data_dir).expanduser() / "watch" / "progress.json"
    if not row.exists():
        return True
    return bool(json.loads(row.read_text(encoding="utf-8")).get("progress", True))


@dataclass
class Served:
    store: Any
    data_dir: Path
    port: int
    is_progress_on: Callable[[Path], bool] = _default_progress_on


_lock = threading.Lock()
_served: Served | None = None


def _public(event: dict) -> dict:
    out = {k: event[k] for k in ("seq", "ts", "kind", "text")}
    if "ok" in event:
        out["ok"] = event["ok"]
    return out


def _job_payload(store: Any, data_dir: Path, job: str, after: int, is_progress_on: Callable[[Path], bool]) -> dict | None:
    events = store.read(job=job)
    if not events:
        return None
    started = events[0]["seq"]
    title_event = next((e for e in events if e["kind"] == "started"), events[0])
    words = store.words_since(max(after, started - 1))
    return {
        "job": job,
        "title": title_event["text"],
        "state": "finished" if events[-1]["kind"] == "finished" else "running",
        "progress": is_progress_on(data_dir),
        "events": [_public(e) for e in store.read(job=job, after=after)],
        "words": [_public(w) for w in words],
        "last_seq": store.last_seq(),
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return

    def _send(self, code: int, body: bytes, kind: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        if not url.path.startswith("/watch/"):
            return self._send(404, b"Not found", "text/plain; charset=utf-8")
        name = url.path[len("/watch/") :]
        as_json = name.endswith(".json")
        job = name[:-5] if as_json else name
        if not JOB.match(job):
            return self._send(404, b"No such job", "text/plain; charset=utf-8")
        served = _served
        if served is None:
            return self._send(503, b"Live watch is not running", "text/plain; charset=utf-8")
        if not as_json:
            return self._send(200, PAGE.encode("utf-8"), "text/html; charset=utf-8")
        try:
            after = int(parse_qs(url.query).get("after", ["0"])[0])
        except ValueError:
            after = 0
        payload = _job_payload(served.store, served.data_dir, job, max(after, 0), served.is_progress_on)
        if payload is None:
            return self._send(404, json.dumps({"error": "no such job"}).encode(), "application/json")
        self._send(200, json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")


def start(
    store: Any,
    data_dir: Path,
    *,
    port_env: str = PORT_ENV,
    default_port: int = DEFAULT_PORT,
    is_progress_on: Callable[[Path], bool] = _default_progress_on,
) -> int:
    """Start the loopback server once per process and return its bound port."""
    global _served
    with _lock:
        if _served is not None:
            return _served.port
        wanted = int(os.environ.get(port_env, default_port))
        try:
            httpd = ThreadingHTTPServer(("127.0.0.1", wanted), Handler)
        except OSError:
            httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        port = httpd.server_address[1]
        threading.Thread(target=httpd.serve_forever, name="live-watch", daemon=True).start()
        watch_dir = Path(data_dir).expanduser() / "watch"
        watch_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        _served = Served(store=store, data_dir=Path(data_dir).expanduser(), port=port, is_progress_on=is_progress_on)
        (watch_dir / "port.json").write_text(json.dumps({"port": port}), encoding="utf-8")
        return port
