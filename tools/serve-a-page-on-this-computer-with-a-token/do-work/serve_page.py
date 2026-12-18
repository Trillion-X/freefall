"""Serve one page on this computer at 127.0.0.1 only, with a token on every POST.

GET / (or /index.html) returns page(token). A POST goes to the route named in posts[path] and must carry the token as
the form field "token", a Host that names this server, and no foreign Origin. A web page open in another tab cannot read
the token, so it cannot post. A route returns (status, body, location); it raises ValueError to answer 400 with its
message. Every response carries a no-store cache header and a content security policy that allows only inline style
and script.
"""

from __future__ import annotations

import html
import secrets
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

MAX_BODY = 4096
CSP = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self'; base-uri 'none'"


def make_handler(page, posts: dict, token: str, port: int):
    hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}

    class Handler(BaseHTTPRequestHandler):
        server_version = "LocalPage"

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
            self._send(200, page(token))

        def do_POST(self) -> None:
            if self.headers.get("Host") not in hosts:
                return self._send(403, "forbidden")
            origin = self.headers.get("Origin")
            if origin is not None and origin != f"http://{self.headers.get('Host')}":
                return self._send(403, "forbidden")
            route = posts.get(self.path)
            if route is None:
                return self._send(404, "not found")
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if length < 0 or length > MAX_BODY:
                return self._send(413, "too large")
            form = {k: v[0] for k, v in parse_qs(self.rfile.read(length).decode("utf-8", "replace"), keep_blank_values=True).items()}
            if not secrets.compare_digest(form.get("token", ""), token):
                return self._send(403, "forbidden")
            try:
                status, body, location = route(form)
            except ValueError as exc:
                return self._send(400, html.escape(str(exc)))
            self._send(status, body, location)

        def log_message(self, format: str, *args) -> None:
            pass

    return Handler


def serve(page, posts: dict, port: int = 8768) -> None:
    """page(token) -> html; posts maps a path to route(form) -> (status, body, location). Runs until interrupted."""
    token = secrets.token_urlsafe(24)
    httpd = ThreadingHTTPServer(("127.0.0.1", port), make_handler(page, posts, token, port))
    print(f"page: http://127.0.0.1:{port}/ (Ctrl-C to stop)", file=sys.stderr, flush=True)
    try:
        httpd.serve_forever()
    finally:
        httpd.server_close()
