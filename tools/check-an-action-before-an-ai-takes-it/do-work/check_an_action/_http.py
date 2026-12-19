"""Small shared HTTP and spec helpers for action deciders and egress checks."""

from __future__ import annotations

import asyncio
import ipaddress

import httpx

DEFAULT_TIMEOUT = httpx.Timeout(connect=10.0, read=60.0, write=30.0, pool=10.0)
LOCAL_TIMEOUT = httpx.Timeout(connect=10.0, read=300.0, write=30.0, pool=10.0)
USER_AGENT = "action-decider/1.0"

_clients: dict[str, tuple[asyncio.AbstractEventLoop, httpx.AsyncClient]] = {}


def is_loopback(host: str | None) -> bool:
    """True when `host` resolves strictly to loopback on this machine."""
    if not host:
        return False
    name = host.strip("[]").lower().rstrip(".")
    if name == "localhost":
        return True
    try:
        ip = ipaddress.ip_address(name)
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        ip = ip.ipv4_mapped
    return ip.is_loopback


def split_spec(spec: str) -> tuple[str, str]:
    """Split 'vendor:model' -> ('vendor', 'model')."""
    vendor, sep, rest = spec.partition(":")
    if not sep:
        return vendor.strip().lower(), ""
    return vendor.strip().lower(), rest.strip()


def timeout_for(url: str) -> httpx.Timeout:
    try:
        host = httpx.URL(url).host
    except Exception:
        return DEFAULT_TIMEOUT
    return LOCAL_TIMEOUT if host and is_loopback(host) else DEFAULT_TIMEOUT


def client(base_url: str = "") -> httpx.AsyncClient:
    """One pooled httpx.AsyncClient per base URL and event loop."""
    loop = asyncio.get_running_loop()
    entry = _clients.get(base_url)
    if entry is None or entry[0] is not loop or entry[1].is_closed:
        host = httpx.URL(base_url).host if base_url else None
        c = httpx.AsyncClient(
            timeout=timeout_for(base_url),
            headers={"user-agent": USER_AGENT},
            trust_env=not is_loopback(host),
        )
        _clients[base_url] = (loop, c)
    else:
        c = entry[1]
    return c


async def aclose_all() -> None:
    """Close pooled clients owned by the current running event loop."""
    loop = asyncio.get_running_loop()
    for key in [k for k, (owner, _) in _clients.items() if owner is loop]:
        await _clients.pop(key)[1].aclose()
