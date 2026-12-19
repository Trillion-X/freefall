"""Thin glue wiring canonical `tools/share-live-screens-and-surfaces` (V80-22) into xdive.

Zero coordinate math, ACL, token signing, WebRTC policy, or overlay translation logic lives here:
every operation delegates 100% to canonical `tools/share-live-screens-and-surfaces`:
- `do-work/signal_server.mjs` (stateless WebRTC P2P HTTP/SSE signaling room + Liquid Glass UI)
- `do-work/surface_coords.py` (deterministic object-fit: contain + Retina + multi-monitor math)
- `do-work/capture_bridge.py` (`OverlayEventTranslator`, `XdiveOverlaySocketClient`, HTTP/SSE helpers)
- `read-data/surface-policies.json` (STUN/TURN/SFU/DataChannel/ACL policy rows)
"""

from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import urllib.parse
from pathlib import Path
from typing import Any

from .. import tools_root

_TOOL_NAME = "share-live-screens-and-surfaces"
_COORDS_REL = Path("do-work") / "surface_coords.py"
_BRIDGE_REL = Path("do-work") / "capture_bridge.py"
_SIGNAL_REL = Path("do-work") / "signal_server.mjs"
_POLICIES_REL = Path("read-data") / "surface-policies.json"

_MODULE_CACHE: dict[tuple[str, str], Any] = {}


def surface_tool_root() -> Path:
    """Locate canonical `tools/share-live-screens-and-surfaces` via FREEFALL_TOOL_REGISTRY or tools_root."""
    env_reg = os.environ.get("FREEFALL_TOOL_REGISTRY")
    bundled = tools_root.root() / _TOOL_NAME
    candidates: list[Path] = []
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / _TOOL_NAME)
    candidates.append(bundled)
    if not env_reg:
        candidates.append(Path.home() / "dev" / "tool-registry" / "tools" / _TOOL_NAME)

    for root in candidates:
        if (
            (root / _COORDS_REL).is_file()
            and (root / _BRIDGE_REL).is_file()
            and (root / _SIGNAL_REL).is_file()
            and (root / _POLICIES_REL).is_file()
        ):
            return root.resolve()

    searched = ", ".join(str(c) for c in candidates)
    raise FileNotFoundError(f"canonical {_TOOL_NAME} tool not found in: {searched}")


def _load_canonical(name: str, rel: Path) -> Any:
    root = surface_tool_root()
    path = (root / rel).resolve()
    cache_key = (name, str(path))
    cached = _MODULE_CACHE.get(cache_key)
    if cached is not None:
        return cached
    do_work = str((root / "do-work").resolve())
    if do_work not in sys.path:
        sys.path.insert(0, do_work)
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise FileNotFoundError(f"cannot load canonical module {name} from {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    try:
        spec.loader.exec_module(module)
    except Exception:
        sys.modules.pop(name, None)
        raise
    _MODULE_CACHE[cache_key] = module
    return module


def surface_coords_module() -> Any:
    """Import canonical `do-work/surface_coords.py`."""
    return _load_canonical("xdive_canonical_surface_coords", _COORDS_REL)


def capture_bridge_module() -> Any:
    """Import canonical `do-work/capture_bridge.py`."""
    surface_coords_module()
    return _load_canonical("xdive_canonical_capture_bridge", _BRIDGE_REL)


def signal_server_path() -> Path:
    """Return path to canonical `do-work/signal_server.mjs`."""
    return (surface_tool_root() / _SIGNAL_REL).resolve()


def surface_policies_path() -> Path:
    """Return path to canonical `read-data/surface-policies.json`."""
    return (surface_tool_root() / _POLICIES_REL).resolve()


class SharedSurfaceSession:
    """Manages one active WebRTC P2P shared-surface room and its canonical overlay translator."""

    def __init__(self) -> None:
        self._proc: subprocess.Popen[str] | None = None
        self.signal_url: str | None = None
        self.room_id: str | None = None
        self.host_token: str | None = None
        self.host_url: str | None = None
        self.invites: dict[str, dict[str, Any]] = {}
        self.translator: Any | None = None

    def share(self, req: dict[str, Any]) -> dict[str, Any]:
        """Start or connect to a canonical signaling room, create a room, and register initial surfaces."""
        bridge = capture_bridge_module()
        host_actor = str(req.get("host_actor") or "host").strip() or "host"
        peer_actor = str(req.get("peer_actor") or "peer").strip() or "peer"
        peer_acl = str(req.get("peer_acl") or "draw").strip() or "draw"
        remote_signal_url = req.get("signal_url")

        if remote_signal_url:
            base_url = str(remote_signal_url).rstrip("/")
            created = bridge.http_json(
                f"{base_url}/rooms",
                method="POST",
                payload={
                    "host_actor": host_actor,
                    "host_computer_id": str(req.get("computer_id") or "host-mac"),
                    "invites": [{"actor_id": peer_actor, "acl_mode": peer_acl}],
                },
            )
            self.signal_url = base_url
            self.room_id = created["room_id"]
            self.host_token = created["host_token"]
            self.host_url = created["host_url"]
            self.invites = dict(created.get("invites") or {})
        else:
            self.stop()
            host = str(req.get("host") or "127.0.0.1")
            port = int(req.get("port", 0))
            argv = [
                "node",
                str(signal_server_path()),
                "--host",
                host,
                "--port",
                str(port),
                "--create-room",
                "--host-actor",
                host_actor,
                "--peer-actor",
                peer_actor,
                "--peer-acl",
                peer_acl,
            ]
            if req.get("public_url"):
                argv.extend(["--public-url", str(req["public_url"])])
            proc = subprocess.Popen(
                argv,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self._proc = proc
            assert proc.stdout is not None
            lines: list[str] = []
            depth = 0
            for line in proc.stdout:
                lines.append(line)
                depth += line.count("{") - line.count("}")
                if depth == 0 and lines:
                    break
            if not lines:
                err = proc.stderr.read() if proc.stderr else ""
                self.stop()
                raise RuntimeError(f"signal_server.mjs failed to start: {err.strip()}")
            boot = json.loads("".join(lines))
            self.signal_url = str(boot["listening"]["url"]).rstrip("/")
            self.room_id = boot["room_id"]
            self.host_token = boot["host_token"]
            self.host_url = boot["host_url"]
            self.invites = {
                peer_actor: {
                    "token": boot["peer_token"],
                    "acl_mode": peer_acl,
                    "join_url": boot["peer_join_url"],
                }
            }

        assert self.room_id is not None
        self.translator = bridge.OverlayEventTranslator(room_id=self.room_id)
        published: list[dict[str, Any]] = []
        for surf in req.get("surfaces") or []:
            published.append(self.publish_surface(surf))

        return {
            "ok": True,
            "room_id": self.room_id,
            "signal_url": self.signal_url,
            "host_url": self.host_url,
            "invites": self.invites,
            "surfaces": published,
        }

    def publish_surface(self, spec: dict[str, Any]) -> dict[str, Any]:
        if not self.signal_url or not self.room_id or not self.host_token or self.translator is None:
            raise ValueError("no active shared surface room; call surface_share first")
        bridge = capture_bridge_module()
        res = bridge.http_json(
            f"{self.signal_url}/rooms/{urllib.parse.quote(self.room_id)}/surfaces",
            method="POST",
            token=self.host_token,
            payload=spec,
        )
        surface = res["surface"]
        self.translator.register_surface(surface)
        return surface

    def join_link(self, req: dict[str, Any]) -> dict[str, Any]:
        """Mint a fresh signed capability invite URL for a remote peer."""
        if not self.signal_url or not self.room_id or not self.host_token:
            raise ValueError("no active shared surface room; call surface_share first")
        bridge = capture_bridge_module()
        actor_id = str(req.get("actor_id") or req.get("peer_actor") or "").strip()
        if not actor_id:
            raise ValueError("surface_join requires actor_id")
        payload: dict[str, Any] = {
            "actor_id": actor_id,
            "actor_kind": str(req.get("actor_kind") or "person"),
            "acl_mode": str(req.get("acl_mode") or "draw"),
        }
        if req.get("allowed_surfaces") is not None:
            payload["allowed_surfaces"] = list(req["allowed_surfaces"])
        if req.get("ttl_seconds") is not None:
            payload["ttl_seconds"] = int(req["ttl_seconds"])
        res = bridge.http_json(
            f"{self.signal_url}/rooms/{urllib.parse.quote(self.room_id)}/invite",
            method="POST",
            token=self.host_token,
            payload=payload,
        )
        self.invites[actor_id] = {
            "token": res["token"],
            "acl_mode": res["claims"]["acl_mode"],
            "join_url": res["join_url"],
        }
        return {
            "ok": True,
            "room_id": self.room_id,
            "actor_id": actor_id,
            "acl_mode": res["claims"]["acl_mode"],
            "token": res["token"],
            "join_url": res["join_url"],
        }

    def list_state(self) -> dict[str, Any]:
        if not self.room_id or self.translator is None:
            return {"active": False, "room_id": None, "surfaces": [], "invites": {}}
        return {
            "active": True,
            "room_id": self.room_id,
            "signal_url": self.signal_url,
            "host_url": self.host_url,
            "invites": {
                k: {"acl_mode": v.get("acl_mode"), "join_url": v.get("join_url")} for k, v in self.invites.items()
            },
            "surfaces": [
                {
                    "surface_id": s.surface_id,
                    "title": s.title,
                    "kind": s.kind,
                    "acl_mode": s.acl_mode,
                    "owner_actor": s.owner_actor,
                }
                for s in self.translator.surfaces.values()
            ],
        }

    def translate_overlay(self, req: dict[str, Any]) -> dict[str, Any]:
        """Translate a normalized `(u, v)` remote overlay event using canonical `OverlayEventTranslator`."""
        if self.translator is None:
            raise ValueError("no active shared surface room; call surface_share first")
        return self.translator.translate(
            req,
            peer_acl_mode=str(req.get("acl_mode") or "draw"),
            is_owner=bool(req.get("is_owner", False)),
            control_approval=req.get("control_approval"),
        )

    def stop(self) -> dict[str, Any]:
        proc = self._proc
        self._proc = None
        if proc is not None:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3.0)
                except subprocess.TimeoutExpired:
                    proc.kill()
            if proc.stdout:
                proc.stdout.close()
            if proc.stderr:
                proc.stderr.close()
        was_active = self.room_id is not None
        self.signal_url = None
        self.room_id = None
        self.host_token = None
        self.host_url = None
        self.invites = {}
        self.translator = None
        return {"ok": True, "stopped": was_active}


__all__ = [
    "SharedSurfaceSession",
    "capture_bridge_module",
    "signal_server_path",
    "surface_coords_module",
    "surface_policies_path",
    "surface_tool_root",
]
