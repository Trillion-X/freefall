# Serve a page on this computer with a token

`do-work/serve_page.py` serves one page at 127.0.0.1 only. GET returns the page the caller builds (given the token it must
embed in its forms). POST routes the caller names must carry that token; a foreign Origin or Host is refused. The
program is product-neutral: it knows no room, comment or person. The Freefall live edit room (src/freefall/room/serve.py)
is its first caller: it builds the page and keeps each comment through its own route.

Run as a library: `from serve_page import serve` with `serve(page, posts, port)`.
