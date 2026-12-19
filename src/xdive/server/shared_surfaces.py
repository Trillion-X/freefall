"""Thin glue wiring canonical `tools/share-anything` + `tools/share-live-screens-and-surfaces` into xdive.

Strict separation of owners:
- `tools/share-anything` (`do-work/share-anything.mjs`, `read-data/share-label.mjs`,
  `read-data/share-anything.json`): ALL sharing grants, canonical labels, target scopes
  (screen, display, window, space layer), per-actor granular DATA-driven permissions
  (actor-agnostic `actor_id` — ZERO human-vs-AI split!), optional `until` expiry,
  and `op: "stop"` / `op: "end"` instant revocation.
- `tools/share-live-screens-and-surfaces` (`do-work/signal_server.mjs`, `do-work/surface_coords.py`,
  `do-work/capture_bridge.py`, `read-data/surface-policies.json`): ONLY the live WebRTC P2P
  video/signaling transport and pixel-locked coordinate mapping.
"""

from __future__ import annotations

import copy
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import urllib.parse
from pathlib import Path
from typing import Any

from .. import tools_root

_TOOL_NAME = "share-live-screens-and-surfaces"
_SHARE_TOOL_NAME = "share-anything"
_COORDS_REL = Path("do-work") / "surface_coords.py"
_BRIDGE_REL = Path("do-work") / "capture_bridge.py"
_SIGNAL_REL = Path("do-work") / "signal_server.mjs"
_POLICIES_REL = Path("read-data") / "surface-policies.json"
_SHARE_MJS_REL = Path("do-work") / "share-anything.mjs"
_SHARE_LABEL_REL = Path("read-data") / "share-label.mjs"

_NODE_SEARCH = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))
_MODULE_CACHE: dict[tuple[str, str], Any] = {}


def _find_node() -> str:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_NODE_SEARCH])
    found = shutil.which("node", path=path)
    if not found:
        raise RuntimeError("node not found on PATH for canonical share-anything")
    return found


def _locate_tool(tool_name: str, required_files: tuple[Path, ...]) -> Path:
    env_reg = os.environ.get("XDIVE_TOOL_REGISTRY") or os.environ.get("TOOL_REGISTRY_DIR")
    bundled = tools_root.root() / tool_name
    candidates: list[Path] = []
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / tool_name)
    candidates.append(bundled)
    if not env_reg:
        candidates.append(Path.home() / "dev" / "tool-registry" / "tools" / tool_name)

    for root in candidates:
        if all((root / rel).is_file() for rel in required_files):
            return root.resolve()

    searched = ", ".join(str(c) for c in candidates)
    raise FileNotFoundError(f"canonical {tool_name} tool not found in: {searched}")


def surface_tool_root() -> Path:
    """Locate canonical `tools/share-live-screens-and-surfaces` via XDIVE_TOOL_REGISTRY or tools_root."""
    return _locate_tool(_TOOL_NAME, (_COORDS_REL, _BRIDGE_REL, _SIGNAL_REL, _POLICIES_REL))


def share_anything_tool_root() -> Path:
    """Locate canonical `tools/share-anything` via XDIVE_TOOL_REGISTRY or tools_root."""
    return _locate_tool(_SHARE_TOOL_NAME, (_SHARE_MJS_REL, _SHARE_LABEL_REL))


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


# ---------------------------------------------------------------- canonical share-anything bridge

_SHARE_RUNNER = """
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';

const { shareMod, labelMod, pyExe, op, input, thing } = JSON.parse(readFileSync(0, 'utf8'));

// Provide canonical `1f:<blake3>` identity via xdive's pinned `blake3` package when
// `@noble/hashes` is not installed in a standalone checkout or bundled .app.
registerHooks({
  load(url, context, nextLoad) {
    if (url.endsWith('/content-identity/read-data/identity.mjs')) {
      const source = `
        import { execFileSync } from 'node:child_process';
        const PY = ${JSON.stringify(pyExe)};
        export function makeHashCodeHexFromBytes(bytes) {
          const buf = Buffer.from(bytes);
          return execFileSync(PY, ['-c', 'import sys, blake3; sys.stdout.write("1f:" + blake3.blake3(sys.stdin.buffer.read()).hexdigest())'], { input: buf, encoding: 'utf8' });
        }
      `;
      return { format: 'module', shortCircuit: true, source };
    }
    return nextLoad(url, context);
  },
});

const sa = await import(pathToFileURL(shareMod).href);
const sl = await import(pathToFileURL(labelMod).href);
try {
  if (op === 'label') {
    process.stdout.write(JSON.stringify({
      ok: true,
      label: sl.labelOf(thing),
      grant: sl.grantOf(thing),
      reach: sl.reachOf(thing),
    }));
  } else {
    const out = sa.shareAnything(input);
    process.stdout.write(JSON.stringify({ ok: true, result: out }));
  }
} catch (err) {
  process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message ?? err) }));
}
"""


def _run_share_anything(op: str, *, input_data: dict[str, Any] | None = None, thing: dict[str, Any] | None = None) -> dict[str, Any]:
    root = share_anything_tool_root()
    payload = {
        "shareMod": str((root / _SHARE_MJS_REL).resolve()),
        "labelMod": str((root / _SHARE_LABEL_REL).resolve()),
        "pyExe": sys.executable,
        "op": op,
        "input": input_data,
        "thing": thing,
    }
    proc = subprocess.run(
        [_find_node(), "--input-type=module", "-e", _SHARE_RUNNER],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        timeout=10,
        check=True,
    )
    out = json.loads(proc.stdout)
    if not out.get("ok"):
        raise ValueError(out.get("error") or f"share-anything {op} refused")
    return out


def share_label_for_target(target_type: str, target_id: str) -> dict[str, Any]:
    """Compute canonical `{label, grant, reach}` via `tools/share-anything/read-data/share-label.mjs`."""
    clean_id = str(target_id).strip().replace("/", ":")
    thing = {"type": str(target_type).strip(), "id": clean_id}
    return _run_share_anything("label", thing=thing)


class ShareAnythingStore:
    """Actor-agnostic grant store executing all share ops through canonical `tools/share-anything`.

    People, AIs, scripts, raccoons — every actor is ONE kind of actor identified solely by `actor_id`
    with open DATA capabilities (ZERO human-vs-AI branches). Raw share keys are returned once and
    never written to disk: only `share-anything.mjs` writes (BLAKE3 digests) are persisted.
    """

    def __init__(self, store_path: str | Path | None = None) -> None:
        self.store_path = Path(store_path).expanduser() if store_path is not None else None
        self._records: dict[str, dict[str, Any]] = {}
        self._capabilities: dict[str, dict[str, list[str]]] = {}
        self._load()

    def _load(self) -> None:
        if self.store_path is None or not self.store_path.is_file():
            return
        try:
            raw = json.loads(self.store_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if isinstance(raw, dict):
            self._records = dict(raw.get("records") or {})
            self._capabilities = dict(raw.get("capabilities") or {})

    def _save(self) -> None:
        if self.store_path is None:
            return
        self.store_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.store_path.with_suffix(self.store_path.suffix + ".tmp")
        tmp.write_text(
            json.dumps({"records": self._records, "capabilities": self._capabilities}, indent=2) + "\n",
            encoding="utf-8",
        )
        os.replace(tmp, self.store_path)

    def _apply_writes(self, writes: list[dict[str, Any]]) -> None:
        for w in writes:
            addr = str(w["address"])
            val = w.get("value")
            if val is None:
                self._records.pop(addr, None)
                self._capabilities.pop(addr, None)
            else:
                self._records[addr] = copy.deepcopy(val)
        self._save()

    def grant(
        self,
        *,
        target_type: str,
        target_id: str,
        actor_ids: list[str] | None = None,
        capabilities: list[str] | None = None,
        actor_capabilities: dict[str, list[str]] | None = None,
        title: str | None = None,
        until: str | None = None,
        link: bool = False,
        can: list[str] | None = None,
        tools: list[str] | None = None,
        now: str | None = None,
    ) -> dict[str, Any]:
        """Grant sharing access for any target scope (screen, display, window, space-layer) via `share-anything`."""
        clean_id = str(target_id).strip().replace("/", ":")
        thing = {"type": str(target_type).strip(), "id": clean_id}
        meta = share_label_for_target(thing["type"], thing["id"])
        grant_addr = meta["grant"]
        kept = self._records.get(grant_addr)

        principals = [str(a).strip() for a in (actor_ids or []) if str(a).strip()]
        req: dict[str, Any] = {
            "op": "share",
            "grant": grant_addr,
            "thing": thing,
            "with": principals,
            "stored": {"kept": kept},
        }
        if title:
            req["title"] = title
        if until is not None:
            req["until"] = until
        if link:
            req["link"] = True
        if can is not None:
            req["can"] = list(can)
        if tools is not None:
            req["tools"] = list(tools)
        if now is not None:
            req["now"] = now

        res = _run_share_anything("run", input_data=req)["result"]
        self._apply_writes(res.get("writes") or [])

        caps_map = self._capabilities.setdefault(grant_addr, {})
        default_caps = [str(c) for c in (capabilities or ["view"])]
        for actor in principals:
            caps_map[actor] = [str(c) for c in (actor_capabilities or {}).get(actor, default_caps)]
        if link:
            caps_map["link"] = default_caps
        self._save()

        return {
            **res,
            "target": thing,
            "actor_capabilities": copy.deepcopy(caps_map),
        }

    def access(self, *, grant: str, can: list[str] | None = None, now: str | None = None) -> dict[str, Any]:
        """Inspect active grant access state via canonical `share-anything` `op: "access"`."""
        kept = self._records.get(grant)
        req: dict[str, Any] = {"op": "access", "grant": grant, "stored": {"kept": kept}}
        if can is not None:
            req["can"] = list(can)
        if now is not None:
            req["now"] = now
        res = _run_share_anything("run", input_data=req)["result"]
        res["actor_capabilities"] = copy.deepcopy(self._capabilities.get(grant, {}))
        return res

    def revoke(
        self,
        *,
        grant: str,
        actor_id: str | None = None,
        op: str = "end",
        can: list[str] | None = None,
        until: str | None = None,
        unused_days: int | None = None,
        now: str | None = None,
    ) -> dict[str, Any]:
        """Revoke or end a share grant instantaneously via canonical `share-anything`."""
        kept = self._records.get(grant)
        is_run = can == ["run"] or (isinstance(kept, dict) and "grant" in kept and "tools" in (kept.get("grant") or {}))
        if op == "end" and is_run and (until is not None or unused_days is not None):
            req: dict[str, Any] = {
                "op": "end",
                "grant": grant,
                "can": ["run"],
                "stored": {"kept": kept},
            }
            if until is not None:
                req["until"] = until
            if unused_days is not None:
                req["unused_days"] = unused_days
            if now is not None:
                req["now"] = now
            res = _run_share_anything("run", input_data=req)["result"]
            self._apply_writes(res.get("writes") or [])
            return res

        # Instant revocation for one actor or everyone (`stop` in share-anything.mjs).
        req = {"op": "stop", "grant": grant, "stored": {"kept": kept}}
        if is_run:
            req["can"] = ["run"]
        if actor_id is not None:
            req["principal"] = str(actor_id).strip()
        if now is not None:
            req["now"] = now
        res = _run_share_anything("run", input_data=req)["result"]
        self._apply_writes(res.get("writes") or [])
        if actor_id is None:
            self._capabilities.pop(grant, None)
        elif grant in self._capabilities:
            self._capabilities[grant].pop(str(actor_id).strip(), None)
        self._save()
        return res

    def list_grants(self, *, now: str | None = None) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        for grant_addr in sorted(self._records):
            kept = self._records[grant_addr]
            is_run = isinstance(kept, dict) and "grant" in kept and "tools" in (kept.get("grant") or {})
            out.append(self.access(grant=grant_addr, can=["run"] if is_run else None, now=now))
        return out


# ---------------------------------------------------------------- WebRTC P2P surface session

class SharedSurfaceSession:
    """Manages one active WebRTC P2P shared-surface room + canonical `share-anything` grants."""

    def __init__(self, *, grants_store_path: str | Path | None = None) -> None:
        self._proc: subprocess.Popen[str] | None = None
        self.signal_url: str | None = None
        self.room_id: str | None = None
        self.host_token: str | None = None
        self.host_url: str | None = None
        self.invites: dict[str, dict[str, Any]] = {}
        self.translator: Any | None = None
        self.grants = ShareAnythingStore(grants_store_path)

    def grant_access(self, req: dict[str, Any]) -> dict[str, Any]:
        """Create/update a canonical `tools/share-anything` grant for a screen, display, window, or space layer."""
        target_type = str(req.get("target_type") or req.get("scope") or "screen").strip()
        target_id = str(req.get("target_id") or req.get("surface_id") or self.room_id or "primary").strip()
        actors = req.get("actor_ids")
        if actors is None and req.get("actor_id"):
            actors = [str(req["actor_id"])]
        return self.grants.grant(
            target_type=target_type,
            target_id=target_id,
            actor_ids=list(actors or []),
            capabilities=req.get("capabilities"),
            actor_capabilities=req.get("actor_capabilities"),
            title=req.get("title"),
            until=req.get("until"),
            link=bool(req.get("link", False)),
            can=req.get("can"),
            tools=req.get("tools"),
            now=req.get("now"),
        )

    def revoke_access(self, req: dict[str, Any]) -> dict[str, Any]:
        """Revoke or end a canonical `tools/share-anything` grant."""
        grant_addr = req.get("grant")
        if not grant_addr:
            meta = share_label_for_target(
                str(req.get("target_type") or req.get("scope") or "screen"),
                str(req.get("target_id") or req.get("surface_id") or self.room_id or "primary"),
            )
            grant_addr = meta["grant"]
        return self.grants.revoke(
            grant=str(grant_addr),
            actor_id=req.get("actor_id"),
            op=str(req.get("op") or "end"),
            can=req.get("can"),
            until=req.get("until"),
            unused_days=req.get("unused_days"),
            now=req.get("now"),
        )

    def share(self, req: dict[str, Any]) -> dict[str, Any]:
        """Start or connect to a canonical signaling room, create a room, and record its `share-anything` grant."""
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
                _find_node(),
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

        # Record the canonical `tools/share-anything` grant for this shared room & actor.
        grant_res = self.grants.grant(
            target_type=str(req.get("target_type") or "surface-room"),
            target_id=self.room_id,
            actor_ids=[peer_actor],
            capabilities=list(req.get("capabilities") or [peer_acl]),
            title=str(req.get("title") or f"Shared surface {self.room_id}"),
            until=req.get("until"),
        )

        return {
            "ok": True,
            "room_id": self.room_id,
            "signal_url": self.signal_url,
            "host_url": self.host_url,
            "invites": self.invites,
            "surfaces": published,
            "grant": grant_res["grant"],
            "share": grant_res,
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
        """Mint a fresh signed capability invite URL + canonical `share-anything` actor grant."""
        if not self.signal_url or not self.room_id or not self.host_token:
            raise ValueError("no active shared surface room; call surface_share first")
        bridge = capture_bridge_module()
        actor_id = str(req.get("actor_id") or req.get("peer_actor") or "").strip()
        if not actor_id:
            raise ValueError("surface_join requires actor_id")
        acl_mode = str(req.get("acl_mode") or "draw")
        payload: dict[str, Any] = {
            "actor_id": actor_id,
            "acl_mode": acl_mode,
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
        grant_res = self.grants.grant(
            target_type=str(req.get("target_type") or "surface-room"),
            target_id=self.room_id,
            actor_ids=[actor_id],
            capabilities=list(req.get("capabilities") or [acl_mode]),
            until=req.get("until"),
        )
        return {
            "ok": True,
            "room_id": self.room_id,
            "actor_id": actor_id,
            "acl_mode": res["claims"]["acl_mode"],
            "token": res["token"],
            "join_url": res["join_url"],
            "grant": grant_res["grant"],
        }

    def list_state(self) -> dict[str, Any]:
        if not self.room_id or self.translator is None:
            return {"active": False, "room_id": None, "surfaces": [], "invites": {}, "grants": self.grants.list_grants()}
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
            "grants": self.grants.list_grants(),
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
        if self.room_id is not None:
            try:
                meta = share_label_for_target("surface-room", self.room_id)
                if meta["grant"] in self.grants._records:
                    self.grants.revoke(grant=meta["grant"], op="end")
            except Exception:
                pass
        self.signal_url = None
        self.room_id = None
        self.host_token = None
        self.host_url = None
        self.invites = {}
        self.translator = None
        return {"ok": True, "stopped": was_active}


__all__ = [
    "ShareAnythingStore",
    "SharedSurfaceSession",
    "capture_bridge_module",
    "share_anything_tool_root",
    "share_label_for_target",
    "signal_server_path",
    "surface_coords_module",
    "surface_policies_path",
    "surface_tool_root",
]
