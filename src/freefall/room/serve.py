"""Serves the live edit room on 127.0.0.1 only. GET / is the page; POST /comment keeps the comment through keep_comment.

A comment is the person's own words, so a POST must carry this server's token (a random value made at start and
written only into the page it serves), a Host that names this server, and no foreign Origin. A web page open in
another tab cannot read the token, so it cannot post a comment.
"""

from __future__ import annotations

import html
import secrets
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs

from .comments import keep_comment
from .page import build

MAX_BODY = 4096
CSP = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self'; base-uri 'none'"


def make_handler(data_dir: str | Path, token: str, port: int):
    hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}

    class Handler(BaseHTTPRequestHandler):
        server_version = "FreefallRoom"

        def _send(self, status: int, body: str = "", location: str | None = None) -> None:
            data = body.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", CSP)
            self.send_header("X-Content-Type-Options", "nosniff")
            if location:
                self.send_header("Location", location)
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self) -> None:
            if self.headers.get("Host") not in hosts:
                return self._send(403, "forbidden")
            if self.path not in ("/", "/index.html"):
                return self._send(404, "not found")
            self._send(200, build(data_dir, token))

        def do_POST(self) -> None:
            if self.headers.get("Host") not in hosts:
                return self._send(403, "forbidden")
            origin = self.headers.get("Origin")
            if origin is not None and origin != f"http://{self.headers.get('Host')}":
                return self._send(403, "forbidden")
            if self.path != "/comment":
                return self._send(404, "not found")
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if length < 0 or length > MAX_BODY:
                return self._send(413, "too large")
            form = parse_qs(self.rfile.read(length).decode("utf-8", "replace"), keep_blank_values=True)
            if not secrets.compare_digest(form.get("token", [""])[0], token):
                return self._send(403, "forbidden")
            try:
                keep_comment(data_dir, form.get("text", [""])[0])
            except ValueError as exc:
                return self._send(400, html.escape(str(exc)))
            self._send(303, "", location="/")

        def log_message(self, format: str, *args) -> None:  # the room is quiet; errors still reach the terminal
            pass

    return Handler


def serve(data_dir: str | Path, port: int = 8768) -> None:
    token = secrets.token_urlsafe(24)
    httpd = ThreadingHTTPServer(("127.0.0.1", port), make_handler(data_dir, token, port))
    print(f"live edit room: http://127.0.0.1:{port}/ (Ctrl-C to stop)", flush=True)
    try:
        httpd.serve_forever()
    finally:
        httpd.server_close()
