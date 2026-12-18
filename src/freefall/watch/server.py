"""The live-watch link: a loopback HTTP server that opens one job's live step.

`GET /watch/<job>` is the page (page.py). `GET /watch/<job>.json?after=N` is the job's
events after sequence N, the words heard since the job started, and its state. Only
127.0.0.1 is bound, so the link opens on this Mac and nowhere else.
"""

from __future__ import annotations

import json
import os
import re
import threading
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from .page import PAGE
from .progress import is_on
from .store import Store

DEFAULT_PORT = 8797
PORT_ENV = "FREEFALL_WATCH_PORT"
JOB = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")


@dataclass
class Served:
    store: Store
    data_dir: Path
    port: int


_lock = threading.Lock()
_served: Served | None = None


def _public(event: dict) -> dict:
    out = {k: event[k] for k in ("seq", "ts", "kind", "text")}
    if "ok" in event:
        out["ok"] = event["ok"]
    return out


def _job_payload(store: Store, data_dir: Path, job: str, after: int) -> dict | None:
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
        "progress": is_on(data_dir),
        "events": [_public(e) for e in store.read(job=job, after=after)],
        "words": [_public(w) for w in words],
        "last_seq": store.last_seq(),
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):  # the link's requests are not logged (they carry the job's words)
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
        name = url.path[len("/watch/"):]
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
        payload = _job_payload(served.store, served.data_dir, job, max(after, 0))
        if payload is None:
            return self._send(404, json.dumps({"error": "no such job"}).encode(), "application/json")
        self._send(200, json.dumps(payload, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")


def start(store: Store, data_dir: Path) -> int:
    """Start the loopback server once per process and return its port."""
    global _served
    with _lock:
        if _served is not None:
            return _served.port
        wanted = int(os.environ.get(PORT_ENV, DEFAULT_PORT))
        try:
            httpd = ThreadingHTTPServer(("127.0.0.1", wanted), Handler)
        except OSError:
            httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)  # the wanted port is taken: any free loopback port
        port = httpd.server_address[1]
        threading.Thread(target=httpd.serve_forever, name="live-watch", daemon=True).start()
        _served = Served(store=store, data_dir=Path(data_dir).expanduser(), port=port)
        (Path(data_dir).expanduser() / "watch" / "port.json").write_text(json.dumps({"port": port}), encoding="utf-8")
        return port
