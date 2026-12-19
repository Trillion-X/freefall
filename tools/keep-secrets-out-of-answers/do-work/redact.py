"""Scrub credentials from text before it is shown or logged (DATA-driven).

Provider gateways sometimes echo requests back in errors: a key in a `?key=` query,
an `Authorization: Bearer ...` header, proxy credentials in a URL, or a raw key in a
message. `redact` replaces every configured key value and token shape loaded from
`read-data/redact-rules.json` with `[redacted]` while preserving status codes,
error types, and support request/trace IDs so errors remain actionable.
"""

from __future__ import annotations

import json
import os
import re
from pathlib import Path
from typing import Iterable, Mapping

_RULES_PATH = Path(__file__).resolve().parents[1] / "read-data" / "redact-rules.json"
_RULES = json.loads(_RULES_PATH.read_text(encoding="utf-8"))

MARK: str = str(_RULES["mark"])
MAX_SCAN: int = int(_RULES["max_scan"])
_SECRET_SUFFIXES: tuple[str, ...] = tuple(_RULES["secret_suffixes"])
_MIN_SECRET_LEN: int = int(_RULES["min_secret_len"])

_extra_envs: set[str] = set()
_key_envs: dict[str, list[str]] = {}

_AUTH_SCHEMES = "(?:" + "|".join(_RULES["auth_schemes"]) + ")"
_QUERY_PARAMS = "(?:" + "|".join(_RULES["query_params"]) + ")"
_HEADER_KEYS = "(?:" + "|".join(_RULES["header_keys"]) + ")"
_ASSIGNMENT_KEYS = "(?:" + "|".join(_RULES["assignment_keys"]) + ")"

_TOKEN = re.compile(r"\S+")


def _scrub_url_credentials(match: re.Match[str]) -> str:
    """Scrub user:password@ in a URL linearly (avoiding quadratic regex backtracking)."""
    token = match.group(0)
    start = token.find("://")
    if start < 0:
        return token
    at = token.rfind("@")
    if at < start + 3:
        return token
    return token[:start] + "://" + MARK + token[at:]


_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{6,}", re.I), r"\1 " + MARK),
    (re.compile(r"(authorization\"?\s*[:=]\s*\"?" + _AUTH_SCHEMES + r"\s+)[^\s\"',;&}]{6,}", re.I), r"\1" + MARK),
    (
        re.compile(
            r"(authorization\"?\s*[:=]\s*\"?)"
            r"(?!\s*(?:(?:Bearer|Basic)|" + _AUTH_SCHEMES + r")\b)[^\r\n\"']+",
            re.I,
        ),
        r"\1" + MARK,
    ),
    (re.compile(r"([?&;]" + _QUERY_PARAMS + r"=)[^&\s\"'<>]+", re.I), r"\1" + MARK),
    (
        re.compile(
            r"(" + _HEADER_KEYS + r"\"?\s*[:=]\s*\"?)"
            r"(?!Bearer\b|Basic\b|" + _AUTH_SCHEMES + r"\b)[^\s\"',;&}]{6,}",
            re.I,
        ),
        r"\1" + MARK,
    ),
    (re.compile(r"(\b" + _ASSIGNMENT_KEYS + r"\"?\s*=\s*\"?)[^\s\"',;&}]{6,}", re.I), r"\1" + MARK),
    *[(re.compile(pat), MARK) for pat in _RULES["token_patterns"]],
]


def remember_env(name: str) -> None:
    """Treat env var `name` as holding a secret from now on."""
    if name:
        _extra_envs.add(name)


def set_key_envs(table: Mapping[str, Iterable[str]]) -> None:
    """Bind caller-supplied vendor -> env var names holding secrets."""
    _key_envs.clear()
    _key_envs.update({str(k): [str(x) for x in v] for k, v in table.items()})


def _secret_env_names() -> set[str]:
    names = {n for envs in _key_envs.values() for n in envs} | _extra_envs
    names |= {k for k in os.environ if k.upper().endswith(_SECRET_SUFFIXES)}
    return names


def configured_secrets() -> list[str]:
    """Values of every key env var that is set, longest first."""
    values = {os.environ.get(n, "") for n in _secret_env_names()}
    return sorted((v for v in values if len(v) >= _MIN_SECRET_LEN), key=len, reverse=True)


def proxy_passwords() -> list[str]:
    """Passwords in active proxies (raw and percent-decoded) so echoed errors are scrubbed."""
    import urllib.request
    from urllib.parse import unquote, urlsplit

    try:
        proxies = urllib.request.getproxies()
    except Exception:
        return []
    out: set[str] = set()
    for url in proxies.values():
        try:
            password = urlsplit(url if "://" in url else f"//{url}").password
        except ValueError:
            continue
        if password:
            out |= {password, unquote(password)}
    return sorted(out)


def redact(text: str, extra: tuple[str, ...] | list[str] = ()) -> str:
    """Scrub configured key values, proxy passwords, `extra` values, URL credentials, and token shapes."""
    if not text:
        return text
    text = text[:MAX_SCAN]
    candidates = (*proxy_passwords(), *extra)
    values = sorted(
        {*configured_secrets(), *(v for v in candidates if v and len(v) >= _MIN_SECRET_LEN)},
        key=len,
        reverse=True,
    )
    for value in values:
        if value in text:
            text = text.replace(value, MARK)
    if "://" in text:
        text = _TOKEN.sub(_scrub_url_credentials, text)
    for pattern, repl in _PATTERNS:
        text = pattern.sub(repl, text)
    return text


_KEYISH_RUN = re.compile(r"(?<![A-Za-z0-9_\-*+/=])[A-Za-z0-9_\-*+/=]{12,}(?![A-Za-z0-9_\-*+/=])")
_LONG_PIECE = 16
_BASE64_MIN = 20

_SUPPORT_ID = re.compile(
    r"(?:" + "|".join(re.escape(p) for p in _RULES["support_id_prefixes"]) + r")[A-Za-z0-9]",
    re.I,
)
_ID_LABEL = re.compile(
    r"\b(?:" + "|".join(_RULES["id_labels"]) + r")[\"']?\s*(?:[:=]|is)?\s*[\"'`(]?\s*$",
    re.I,
)


def _looks_random(piece: str) -> bool:
    if len(piece) < _LONG_PIECE:
        return False
    digits = sum(c.isdigit() for c in piece)
    letters = sum(c.isalpha() for c in piece)
    return digits >= 2 and letters >= 2 and len(set(piece)) >= 10


def _looks_base64(run: str) -> bool:
    compact = "".join(c for c in run if c.isalnum())
    if len(compact) < _BASE64_MIN or not _looks_random(compact):
        return False
    kinds = ["d" if c.isdigit() else "u" if c.isupper() else "l" for c in compact]
    switches = sum(a != b for a, b in zip(kinds, kinds[1:]))
    return switches >= 0.3 * len(compact)


def _is_support_id(match: re.Match[str]) -> bool:
    run = match.group(0)
    if _SUPPORT_ID.match(run):
        return True
    before = match.string[max(0, match.start() - 40) : match.start()]
    return bool(_ID_LABEL.search(before))


def _scrub_keyish(match: re.Match[str]) -> str:
    run = match.group(0)
    if _is_support_id(match):
        return run
    if "****" in run and re.search(r"[A-Za-z0-9]", run):
        return MARK
    if any(_looks_random(p) for p in re.split(r"[-_*+/=]", run)):
        return MARK
    if any(c in run for c in "+/=") and _looks_base64(run):
        return MARK
    return run


def scrub_long_tokens(text: str) -> str:
    """Scrub unknown-shape high-entropy key tokens while keeping support request/trace IDs."""
    if not text:
        return text
    return _KEYISH_RUN.sub(_scrub_keyish, text[:MAX_SCAN])


def redact_provider_text(text: str, extra: tuple[str, ...] | list[str] = ()) -> str:
    """Run `redact`, then `scrub_long_tokens` on provider error text."""
    return scrub_long_tokens(redact(text, extra))


_URL = re.compile(r"\b[A-Za-z][A-Za-z0-9+.\-]*://[^\s'\"<>]+")


def _url_end(url: str) -> int:
    end = len(url)
    host_start = url.find("://") + 3
    host_end = min((j for j in (url.find(c, host_start) for c in "/?#") if j >= 0), default=end)
    paren = min((j for j in (url.find(c, host_start, host_end) for c in "()") if j >= 0), default=-1)
    if paren >= 0:
        end = paren
    open_at: list[int] = []
    for i, ch in enumerate(url[:end]):
        if ch == "(":
            open_at.append(i)
        elif ch == ")":
            if open_at:
                open_at.pop()
            else:
                end = i
                break
    if open_at and open_at[0] < end:
        end = open_at[0]
    while end and url[end - 1] in ".,;:!?":
        end -= 1
    return end


def _url_origin(match: re.Match[str]) -> str:
    from urllib.parse import urlsplit

    whole = match.group(0)
    end = _url_end(whole)
    url, tail = whole[:end], whole[end:]
    if tail:
        tail = _URL.sub(_url_origin, tail) if "://" in tail else tail
    scheme_end = url.find("://")
    at = url.rfind("@")
    if at > scheme_end:
        url = url[: scheme_end + 3] + url[at + 1 :]
    try:
        parts = urlsplit(url)
        host = parts.hostname
        port = parts.port
    except ValueError:
        return "[url]" + tail
    if not host:
        return "[url]" + tail
    rest = "/…" if parts.path.strip("/") or parts.query or parts.fragment else ""
    return f"{parts.scheme}://{host}{f':{port}' if port else ''}{rest}{tail}"


def error_text(exc: BaseException, limit: int = 300) -> str:
    """Return a single safe, redacted error line with URLs trimmed to scheme://host[:port]."""
    name = type(exc).__name__
    detail = str(exc).strip()
    if name == "JSONDecodeError":
        detail = f"the reply was not valid JSON ({detail})"
    try:
        request = getattr(exc, "request", None)
    except RuntimeError:
        request = None
    url = getattr(request, "url", None)
    host = getattr(url, "host", None) if url is not None else None
    text = detail if name == "ProviderError" and detail else f"{name}: {detail}" if detail else name
    if host and host not in detail:
        text += f" ({host})"
    text = _URL.sub(_url_origin, redact(text))
    return " ".join(text.split())[:limit]
