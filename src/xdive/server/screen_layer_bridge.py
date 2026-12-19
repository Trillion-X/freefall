"""Live Screen-Layer HTTP + WebSocket Host Bridge.

Composes all canonical BUDAG owners on one loopback HTTP+WebSocket port
(default `127.0.0.1:8766`, or next free port; published to `~/.xdive/screen-layer-url`
and control-socket `status`/`hello`):

- `tools/screens/show/built/screen-layer-host.{html,js,css}` served at `/`
- `tools/addressed-marks/do-work/marks_store.py` (`AddressedMarksStore` at `~/.xdive/addressed-marks/`)
- `tools/keep-a-space-board/do-work/board_store.py` (`SpaceBoardStore` at `~/.xdive/space-board/` + `item-kinds.json`)
- `src/xdive/server/space_layers.py` (canonical `tools/share-cursors-between-people-and-computers/do-work/space_layer.py`)
- `tools/build-a-screen-from-patches/read-data/recipe-versions.mjs` (strict atomic RFC 6902 child versions + append-only revert)
"""

from __future__ import annotations

import asyncio
import copy
import json
import os
import shutil
import socket
import subprocess
import urllib.parse
from pathlib import Path
from typing import Any

import uvicorn
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route, WebSocketRoute
from starlette.websockets import WebSocket, WebSocketDisconnect

from .._budag import load_tool_file, tool_dir
from .. import marks_adapter
from . import space_layers

DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 8766
DEFAULT_SPACE_ID = "xdive-screen-layer"
_NODE_SEARCH = ("/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.nvm/versions/node/v25.3.0/bin"))

_board_mod = load_tool_file(
    "keep-a-space-board",
    "do-work/board_store.py",
    module_name="xdive_canonical_board_store",
)
SpaceBoardStore = _board_mod.SpaceBoardStore
load_item_kinds = _board_mod.load_item_kinds


def _find_node() -> str | None:
    path = os.pathsep.join([os.environ.get("PATH", ""), *_NODE_SEARCH])
    return shutil.which("node", path=path)


_RECIPE_RUNNER = """
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { mod, op, tree, args } = JSON.parse(readFileSync(0, 'utf8'));
const m = await import(pathToFileURL(mod).href);
try {
  let out;
  if (op === 'create') {
    out = { ok: true, tree: m.createVersionTree(args.recipe, args.actor, { note: args.note || '' }) };
  } else if (op === 'patch') {
    const res = m.applyChildPatch(tree, args.parent_version_id || tree.headId, args.actor, args.ops, { note: args.note || '' });
    out = { ok: true, tree: res.tree, version: res.version };
  } else if (op === 'revert') {
    const res = m.revertToVersion(tree, args.target_version_id, args.actor, { note: args.note || '' });
    out = { ok: true, tree: res.tree, version: res.version };
  } else {
    out = { ok: false, error: 'unknown op: ' + op };
  }
  process.stdout.write(JSON.stringify(out));
} catch (err) {
  process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message ?? err) }));
}
"""


def _run_recipe_versions(op: str, tree: dict[str, Any] | None, args: dict[str, Any]) -> dict[str, Any]:
    """Execute strict RFC 6902 recipe version ops via canonical `recipe-versions.mjs`."""
    node = _find_node()
    mod_path = (tool_dir("build-a-screen-from-patches") / "read-data" / "recipe-versions.mjs").resolve()
    if not node or not mod_path.is_file():
        raise RuntimeError(f"canonical recipe-versions.mjs unavailable ({mod_path})")
    payload = {"mod": str(mod_path), "op": op, "tree": tree, "args": args}
    proc = subprocess.run(
        [node, "--input-type=module", "-e", _RECIPE_RUNNER],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        timeout=10,
        check=True,
    )
    out = json.loads(proc.stdout)
    if not out.get("ok"):
        raise ValueError(out.get("error") or f"recipe-versions {op} refused")
    return out


def _pick_free_port(host: str, preferred: int) -> int:
    if preferred > 0:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.bind((host, preferred))
                return preferred
            except OSError:
                pass
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind((host, 0))
        return int(sock.getsockname()[1])


class ScreenLayerBridge:
    """Loopback HTTP + WebSocket bridge uniting addressed-marks, space-board, space-layers, and screens."""

    def __init__(
        self,
        *,
        data_dir: str | Path | None = None,
        host: str = DEFAULT_HOST,
        port: int = DEFAULT_PORT,
        url_file: str | Path | None = None,
        space_store: Any | None = None,
    ) -> None:
        base = Path(data_dir).expanduser() if data_dir is not None else (Path.home() / ".xdive")
        self.data_dir = base
        self.host = host
        self.preferred_port = int(port)
        self.port: int = 0
        self.url_file = Path(url_file).expanduser() if url_file is not None else (base / "screen-layer-url")

        self.marks_store = marks_adapter.AddressedMarksStore(base / "addressed-marks")
        self.board_store = SpaceBoardStore(base / "space-board")
        self.item_kinds = load_item_kinds(
            (tool_dir("keep-a-space-board") / "read-data" / "item-kinds.json").resolve()
        )
        self.space_store = space_store if space_store is not None else space_layers.new_store()
        self.space_store.configure_space(DEFAULT_SPACE_ID, owner="actor:local", title="xdive Screen Layer")
        self.space_store.grant(
            {"space_id": DEFAULT_SPACE_ID, "actor_id": "actor:local", "role": "owner", "state": "active"}
        )

        # Layer metadata rows (synchronized with SpaceLayer grants/items; actor-agnostic DATA).
        self._layers: list[dict[str, Any]] = [
            {
                "path": "/workspace/default",
                "name": "Default",
                "made_by": "actor:local",
                "visible": True,
                "locked": False,
                "opacity": 1.0,
            }
        ]
        self._active_layer_path: str = "/workspace/default"
        self._recipe_trees: dict[str, dict[str, Any]] = {}
        self._hydrate_recipes_from_board()

        self._ws_clients: set[WebSocket] = set()
        self._server: uvicorn.Server | None = None
        self._server_task: asyncio.Task[None] | None = None
        self._built_dir = (tool_dir("screens") / "show" / "built").resolve()
        self.app = self._build_app()

    def _hydrate_recipes_from_board(self) -> None:
        for item in self.board_store.list():
            data = item.get("data")
            if isinstance(data, dict) and isinstance(data.get("version_tree"), dict):
                self._recipe_trees[item["id"]] = copy.deepcopy(data["version_tree"])

    @property
    def url(self) -> str:
        return f"http://{self.host}:{self.port}" if self.port else ""

    @property
    def ws_url(self) -> str:
        return f"ws://{self.host}:{self.port}/ws" if self.port else ""

    # ---------------------------------------------------------------- state snapshot

    def list_layers(self) -> list[dict[str, Any]]:
        return [copy.deepcopy(row) for row in self._layers]

    def _ensure_layer(self, path: str, *, made_by: str = "actor:local", name: str | None = None) -> dict[str, Any]:
        norm = str(path or "/workspace/default").strip() or "/workspace/default"
        for row in self._layers:
            if row["path"] == norm:
                return row
        label = name or norm.rsplit("/", 1)[-1].replace("-", " ").title() or "Layer"
        row = {
            "path": norm,
            "name": label,
            "made_by": str(made_by),
            "visible": True,
            "locked": False,
            "opacity": 1.0,
        }
        self._layers.append(row)
        self._publish_layer_to_space(row)
        return row

    def _publish_layer_to_space(self, layer: dict[str, Any]) -> None:
        actor = str(layer.get("made_by") or "actor:local")
        try:
            self.space_store.grant(
                {"space_id": DEFAULT_SPACE_ID, "actor_id": actor, "role": "editor", "state": "active"}
            )
            space_layers.space_layer_publish(
                self.space_store,
                {
                    "space_id": DEFAULT_SPACE_ID,
                    "actor_id": actor,
                    "requester_actor_id": actor,
                    "item": {
                        "id": f"layer:{layer['path']}",
                        "space_id": DEFAULT_SPACE_ID,
                        "actor_id": actor,
                        "kind": "layer",
                        "x": 0.0,
                        "y": 0.0,
                        "payload": copy.deepcopy(layer),
                    },
                },
            )
        except Exception:
            pass

    def _enriched_items(self) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        for item in self.board_store.list():
            row = copy.deepcopy(item)
            tree = self._recipe_trees.get(row["id"])
            if tree is not None:
                row["version_tree"] = copy.deepcopy(tree)
            out.append(row)
        return out

    def snapshot(self) -> dict[str, Any]:
        marks_snap = self.marks_store.snapshot()
        return {
            "operations": marks_snap["operations"],
            "marks": marks_snap["operations"],
            "styles": marks_snap["styles"],
            "tools": marks_snap["tools"],
            "items": self._enriched_items(),
            "item_kinds": copy.deepcopy(self.item_kinds),
            "layers": self.list_layers(),
            "activeLayerPath": self._active_layer_path,
            "active_layer": self._active_layer_path,
            "screen_recipes": copy.deepcopy(self._recipe_trees),
        }

    # ---------------------------------------------------------------- WebSocket fan-out

    async def broadcast(self, message: dict[str, Any], *, exclude: WebSocket | None = None) -> None:
        if not self._ws_clients:
            return
        text = json.dumps(message, separators=(",", ":"), ensure_ascii=False)
        dead: list[WebSocket] = []
        for ws in list(self._ws_clients):
            if ws is exclude:
                continue
            try:
                await ws.send_text(text)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self._ws_clients.discard(ws)

    # ---------------------------------------------------------------- mark / act operations

    def apply_mark_payload(self, payload: dict[str, Any]) -> list[dict[str, Any]]:
        """Persist one or more mark operations (canonical, undo/clear/move, or legacy `lines`)."""
        created: list[dict[str, Any]] = []
        action = str(payload.get("action") or "").strip().lower()
        if action == "undo":
            op = self.marks_store.undo(
                target_address=payload.get("target_address"),
                layer_path=payload.get("layer_path"),
                made_by=payload.get("made_by"),
            )
            if op is not None:
                created.append(op)
            return created
        if action == "clear":
            op = self.marks_store.clear(
                target_address=payload.get("target_address"),
                layer_path=payload.get("layer_path"),
                made_by=payload.get("made_by"),
            )
            if op is not None:
                created.append(op)
            return created
        if action == "move" and payload.get("ref"):
            op = self.marks_store.move_mark(
                str(payload["ref"]),
                float(payload.get("dx", 0.0)),
                float(payload.get("dy", 0.0)),
                target=payload.get("target"),
                made_by=payload.get("made_by"),
                layer_path=payload.get("layer_path"),
            )
            created.append(op)
            return created

        lines = payload.get("lines")
        if isinstance(lines, list):
            return self.apply_act_draw_lines(
                lines,
                made_by=str(payload.get("made_by") or "actor:xdive"),
                layer_path=payload.get("layer_path") or self._active_layer_path,
                target=payload.get("target"),
            )

        raw_op = payload.get("operation") if isinstance(payload.get("operation"), dict) else payload
        if "body" in raw_op or "tool_ref" in raw_op:
            # Deduplicate by id if already recorded (REST + WS double-send from client).
            op_id = raw_op.get("id")
            if op_id and any(o.get("id") == op_id for o in self.marks_store.list_operations()):
                existing = next(o for o in self.marks_store.list_operations() if o.get("id") == op_id)
                return [existing]
            if raw_op.get("layer_path"):
                self._ensure_layer(str(raw_op["layer_path"]), made_by=str(raw_op.get("made_by") or "actor:local"))
            created.append(self.marks_store.append_operation(raw_op))
        else:
            op = self.marks_store.append_legacy_mark(raw_op, target=payload.get("target"))
            created.append(op)
        return created

    def apply_act_draw_lines(
        self,
        lines: list[str],
        *,
        made_by: str = "actor:xdive",
        layer_path: str | None = None,
        target: dict[str, Any] | None = None,
    ) -> list[dict[str, Any]]:
        """Convert control-socket/session `act` draw lines via `legacy_mark_to_operation` into `AddressedMarksStore`."""
        layer = layer_path or self._active_layer_path
        ops: list[dict[str, Any]] = []
        for raw_line in lines:
            text = str(raw_line or "").strip()
            if not text:
                continue
            verb = text.split(None, 1)[0].lower()
            if verb == "clear":
                cleared = self.marks_store.clear(
                    target_address=(target or {}).get("address") if isinstance(target, dict) else None,
                    layer_path=None,
                    made_by=made_by,
                )
                if cleared is not None:
                    ops.append(cleared)
                continue
            if verb == "undo":
                undone = self.marks_store.undo(made_by=made_by)
                if undone is not None:
                    ops.append(undone)
                continue
            op = marks_adapter.command_to_operation(
                text,
                made_by=made_by,
                layer_path=layer,
                target=target,
                tools=self.marks_store.list_tools(),
            )
            saved = self.marks_store.append_operation(op)
            ops.append(saved)
        return ops

    async def apply_act_draw_lines_and_broadcast(
        self,
        lines: list[str],
        *,
        made_by: str = "actor:xdive",
        layer_path: str | None = None,
        target: dict[str, Any] | None = None,
    ) -> list[dict[str, Any]]:
        ops = self.apply_act_draw_lines(lines, made_by=made_by, layer_path=layer_path, target=target)
        for op in ops:
            await self.broadcast({"type": "mark:operation", "operation": op})
        return ops

    # ---------------------------------------------------------------- board items

    def _put_board_item(self, raw: dict[str, Any]) -> dict[str, Any]:
        layer = str(raw.get("layer_path") or self._active_layer_path)
        made_by = str(raw.get("made_by") or "actor:local")
        self._ensure_layer(layer, made_by=made_by)
        data = copy.deepcopy(raw.get("data") if isinstance(raw.get("data"), dict) else {})
        version_tree = raw.get("version_tree")
        if isinstance(version_tree, dict):
            data["version_tree"] = copy.deepcopy(version_tree)
        item = self.board_store.put(
            kind=str(raw.get("kind") or "url"),
            x=float(raw.get("x", 120.0)),
            y=float(raw.get("y", 120.0)),
            width=float(raw["width"]) if raw.get("width") is not None else None,
            height=float(raw["height"]) if raw.get("height") is not None else None,
            data=data,
            title=raw.get("title"),
            layer_path=layer,
            made_by=made_by,
            item_id=raw.get("id"),
        )
        if isinstance(version_tree, dict):
            self._recipe_trees[item["id"]] = copy.deepcopy(version_tree)
            item["version_tree"] = copy.deepcopy(version_tree)
        elif item.get("supports_improve"):
            base_recipe = data.get("recipe") if isinstance(data.get("recipe"), dict) else {"title": item["title"], "nodes": []}
            created = _run_recipe_versions("create", None, {"recipe": base_recipe, "actor": made_by, "note": "initial"})
            self._recipe_trees[item["id"]] = created["tree"]
            self.board_store.patch_data(item["id"], {"recipe": base_recipe, "version_tree": created["tree"]}, made_by=made_by)
            item = self.board_store.get(item["id"])
            item["version_tree"] = copy.deepcopy(created["tree"])
        return item

    # ---------------------------------------------------------------- screen recipe patch / revert

    def patch_screen_item(
        self,
        *,
        item_id: str,
        ops: list[dict[str, Any]],
        actor: str = "actor:local",
        parent_version_id: str | None = None,
        note: str = "",
    ) -> dict[str, Any]:
        item = self.board_store.get(item_id)
        if item is None:
            raise KeyError(f"unknown board item: {item_id}")
        tree = self._recipe_trees.get(item_id)
        if tree is None:
            base_recipe = (item.get("data") or {}).get("recipe")
            if not isinstance(base_recipe, dict):
                base_recipe = {"title": item.get("title") or "Screen", "nodes": []}
            tree = _run_recipe_versions("create", None, {"recipe": base_recipe, "actor": actor, "note": "initial"})["tree"]
        res = _run_recipe_versions(
            "patch",
            tree,
            {
                "parent_version_id": parent_version_id or tree["headId"],
                "actor": actor,
                "ops": ops,
                "note": note,
            },
        )
        self._recipe_trees[item_id] = res["tree"]
        updated = self.board_store.patch_data(
            item_id,
            {"recipe": res["version"]["recipe"], "version_tree": res["tree"]},
            made_by=actor,
        )
        updated["version_tree"] = copy.deepcopy(res["tree"])
        return {"item": updated, "version": res["version"], "version_tree": res["tree"]}

    def revert_screen_item(
        self,
        *,
        item_id: str,
        target_version_id: str,
        actor: str = "actor:local",
        note: str = "",
    ) -> dict[str, Any]:
        item = self.board_store.get(item_id)
        if item is None:
            raise KeyError(f"unknown board item: {item_id}")
        tree = self._recipe_trees.get(item_id)
        if tree is None:
            raise ValueError(f"item {item_id} has no recipe version tree")
        res = _run_recipe_versions(
            "revert",
            tree,
            {"target_version_id": target_version_id, "actor": actor, "note": note},
        )
        self._recipe_trees[item_id] = res["tree"]
        updated = self.board_store.patch_data(
            item_id,
            {"recipe": res["version"]["recipe"], "version_tree": res["tree"]},
            made_by=actor,
        )
        updated["version_tree"] = copy.deepcopy(res["tree"])
        return {"item": updated, "version": res["version"], "version_tree": res["tree"]}

    # ---------------------------------------------------------------- HTTP + WS Starlette app

    def _serve_built(self, filename: str, content_type: str) -> Response:
        path = self._built_dir / filename
        if not path.is_file():
            return JSONResponse({"ok": False, "error": f"missing built asset: {filename}"}, status_code=404)
        return Response(content=path.read_bytes(), media_type=content_type)

    def _build_app(self) -> Starlette:
        async def get_index(_req: Request) -> Response:
            return self._serve_built("screen-layer-host.html", "text/html; charset=utf-8")

        async def get_js(_req: Request) -> Response:
            return self._serve_built("screen-layer-host.js", "application/javascript; charset=utf-8")

        async def get_css(_req: Request) -> Response:
            return self._serve_built("screen-layer-host.css", "text/css; charset=utf-8")

        async def get_state(_req: Request) -> Response:
            return JSONResponse(self.snapshot())

        async def post_marks(req: Request) -> Response:
            body = await req.json()
            try:
                ops = self.apply_mark_payload(body if isinstance(body, dict) else {})
            except Exception as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=400)
            for op in ops:
                await self.broadcast({"type": "mark:operation", "operation": op})
            return JSONResponse({"ok": True, "operations": ops, "operation": ops[-1] if ops else None})

        async def post_styles(req: Request) -> Response:
            body = await req.json()
            raw = body.get("style") if isinstance(body, dict) and isinstance(body.get("style"), dict) else body
            if not isinstance(raw, dict):
                return JSONResponse({"ok": False, "error": "style must be an object"}, status_code=400)
            saved = self.marks_store.record_style(raw)
            await self.broadcast({"type": "mark:style", "style": saved})
            return JSONResponse({"ok": True, "style": saved})

        async def post_tools(req: Request) -> Response:
            body = await req.json()
            raw = body.get("tool") if isinstance(body, dict) and isinstance(body.get("tool"), dict) else body
            if not isinstance(raw, dict):
                return JSONResponse({"ok": False, "error": "tool must be an object"}, status_code=400)
            saved = self.marks_store.record_tool(raw)
            await self.broadcast({"type": "mark:tool", "tool": saved})
            return JSONResponse({"ok": True, "tool": saved})

        async def handle_items(req: Request) -> Response:
            if req.method == "GET":
                layer = req.query_params.get("layer_path")
                items = [it for it in self._enriched_items() if not layer or it.get("layer_path") == layer]
                return JSONResponse({"ok": True, "items": items, "item_kinds": self.item_kinds})
            body = await req.json()
            if not isinstance(body, dict):
                return JSONResponse({"ok": False, "error": "item payload must be an object"}, status_code=400)
            action = str(body.get("action") or ("remove" if req.method == "DELETE" else "put")).strip().lower()
            try:
                if action == "put":
                    raw_item = body.get("item") if isinstance(body.get("item"), dict) else body
                    item = self._put_board_item(raw_item)
                    await self.broadcast({"type": "item:put", "item": item})
                    return JSONResponse({"ok": True, "item": item})
                if action == "move":
                    item = self.board_store.move(
                        str(body["id"]),
                        float(body["x"]),
                        float(body["y"]),
                        made_by=body.get("made_by"),
                    )
                    if item["id"] in self._recipe_trees:
                        item["version_tree"] = copy.deepcopy(self._recipe_trees[item["id"]])
                    await self.broadcast({"type": "item:put", "item": item})
                    return JSONResponse({"ok": True, "item": item})
                if action == "resize":
                    item = self.board_store.resize(
                        str(body["id"]),
                        float(body["width"]),
                        float(body["height"]),
                        made_by=body.get("made_by"),
                    )
                    if item["id"] in self._recipe_trees:
                        item["version_tree"] = copy.deepcopy(self._recipe_trees[item["id"]])
                    await self.broadcast({"type": "item:put", "item": item})
                    return JSONResponse({"ok": True, "item": item})
                if action == "select":
                    items = self.board_store.select(list(body.get("selected_ids") or []), made_by=body.get("made_by"))
                    return JSONResponse({"ok": True, "items": items})
                if action == "remove":
                    item_id = str(body["id"])
                    removed = self.board_store.remove(item_id, made_by=body.get("made_by"))
                    self._recipe_trees.pop(item_id, None)
                    await self.broadcast({"type": "item:remove", "id": item_id})
                    return JSONResponse({"ok": True, "removed": removed, "id": item_id})
                return JSONResponse({"ok": False, "error": f"unknown item action: {action}"}, status_code=400)
            except KeyError as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=404)
            except Exception as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=400)

        async def handle_item_by_id(req: Request) -> Response:
            item_id = urllib.parse.unquote(req.path_params["item_id"])
            if req.method == "DELETE":
                removed = self.board_store.remove(item_id)
                self._recipe_trees.pop(item_id, None)
                if not removed:
                    return JSONResponse({"ok": False, "error": f"unknown item: {item_id}"}, status_code=404)
                await self.broadcast({"type": "item:remove", "id": item_id})
                return JSONResponse({"ok": True, "removed": True, "id": item_id})
            body = await req.json()
            if not isinstance(body, dict):
                return JSONResponse({"ok": False, "error": "patch payload must be an object"}, status_code=400)
            try:
                item = self.board_store.get(item_id)
                if item is None:
                    return JSONResponse({"ok": False, "error": f"unknown item: {item_id}"}, status_code=404)
                if "x" in body and "y" in body:
                    item = self.board_store.move(item_id, float(body["x"]), float(body["y"]), made_by=body.get("made_by"))
                if "width" in body and "height" in body:
                    item = self.board_store.resize(
                        item_id, float(body["width"]), float(body["height"]), made_by=body.get("made_by")
                    )
                if "data" in body:
                    item = self.board_store.patch_data(item_id, body["data"], made_by=body.get("made_by"))
                if item_id in self._recipe_trees:
                    item["version_tree"] = copy.deepcopy(self._recipe_trees[item_id])
                await self.broadcast({"type": "item:put", "item": item})
                return JSONResponse({"ok": True, "item": item})
            except Exception as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=400)

        async def handle_layers(req: Request) -> Response:
            if req.method == "GET":
                return JSONResponse(
                    {
                        "ok": True,
                        "layers": self.list_layers(),
                        "activeLayerPath": self._active_layer_path,
                        "active_layer": self._active_layer_path,
                    }
                )
            body = await req.json() if req.method in ("POST", "PATCH", "DELETE") else {}
            if not isinstance(body, dict):
                return JSONResponse({"ok": False, "error": "layer payload must be an object"}, status_code=400)
            action = str(
                body.get("action")
                or ("delete" if req.method == "DELETE" else "update" if req.method == "PATCH" else "create")
            ).strip().lower()
            if action == "toggle":
                path = str(body.get("path") or self._active_layer_path)
                for row in self._layers:
                    if row["path"] == path:
                        row["visible"] = not bool(row.get("visible", True))
                        self._publish_layer_to_space(row)
            elif action == "activate":
                path = str(body.get("path") or self._active_layer_path)
                self._ensure_layer(path, made_by=str(body.get("made_by") or "actor:local"))
                self._active_layer_path = path
            elif action in ("delete", "remove"):
                path = str(body.get("path") or "")
                self._layers = [row for row in self._layers if row["path"] != path]
                if not self._layers:
                    self._ensure_layer("/workspace/default")
                if self._active_layer_path == path:
                    self._active_layer_path = self._layers[0]["path"]
            elif action == "update":
                path = str(body.get("path") or self._active_layer_path)
                row = self._ensure_layer(path, made_by=str(body.get("made_by") or "actor:local"))
                for key in ("name", "visible", "locked", "opacity"):
                    if key in body:
                        row[key] = body[key]
                self._publish_layer_to_space(row)
            else:
                raw_layer = body.get("layer") if isinstance(body.get("layer"), dict) else body
                path = str(raw_layer.get("path") or "").strip()
                if not path:
                    name = str(raw_layer.get("name") or "Layer").strip()
                    slug = "".join(ch if ch.isalnum() or ch in "-_" else "-" for ch in name.lower()).strip("-") or "layer"
                    path = f"/workspace/{slug}"
                row = self._ensure_layer(
                    path,
                    made_by=str(raw_layer.get("made_by") or "actor:local"),
                    name=raw_layer.get("name"),
                )
                for key in ("visible", "locked", "opacity"):
                    if key in raw_layer:
                        row[key] = raw_layer[key]
                if body.get("activate", True):
                    self._active_layer_path = row["path"]
                self._publish_layer_to_space(row)

            layers_now = self.list_layers()
            await self.broadcast(
                {"type": "layers", "layers": layers_now, "activeLayerPath": self._active_layer_path}
            )
            return JSONResponse(
                {
                    "ok": True,
                    "layers": layers_now,
                    "activeLayerPath": self._active_layer_path,
                    "active_layer": self._active_layer_path,
                }
            )

        async def post_screens_patch(req: Request) -> Response:
            body = await req.json()
            if not isinstance(body, dict):
                return JSONResponse({"ok": False, "error": "patch body must be an object"}, status_code=400)
            try:
                res = self.patch_screen_item(
                    item_id=str(body["item_id"]),
                    ops=list(body.get("ops") or []),
                    actor=str(body.get("actor") or "actor:local"),
                    parent_version_id=body.get("parent_version_id"),
                    note=str(body.get("note") or ""),
                )
            except KeyError as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=404)
            except Exception as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=400)
            await self.broadcast(
                {
                    "type": "screen:patch",
                    "item_id": res["item"]["id"],
                    "version": res["version"],
                    "version_tree": res["version_tree"],
                }
            )
            await self.broadcast({"type": "item:put", "item": res["item"]})
            return JSONResponse({"ok": True, **res})

        async def post_screens_revert(req: Request) -> Response:
            body = await req.json()
            if not isinstance(body, dict):
                return JSONResponse({"ok": False, "error": "revert body must be an object"}, status_code=400)
            try:
                res = self.revert_screen_item(
                    item_id=str(body["item_id"]),
                    target_version_id=str(body["target_version_id"]),
                    actor=str(body.get("actor") or "actor:local"),
                    note=str(body.get("note") or ""),
                )
            except KeyError as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=404)
            except Exception as exc:
                return JSONResponse({"ok": False, "error": str(exc)}, status_code=400)
            await self.broadcast(
                {
                    "type": "screen:revert",
                    "item_id": res["item"]["id"],
                    "version": res["version"],
                    "version_tree": res["version_tree"],
                }
            )
            await self.broadcast({"type": "item:put", "item": res["item"]})
            return JSONResponse({"ok": True, **res})

        async def ws_endpoint(ws: WebSocket) -> None:
            await ws.accept()
            self._ws_clients.add(ws)
            try:
                await ws.send_text(json.dumps({"type": "state", "state": self.snapshot()}, separators=(",", ":")))
                while True:
                    raw = await ws.receive_text()
                    try:
                        msg = json.loads(raw)
                    except json.JSONDecodeError:
                        continue
                    if not isinstance(msg, dict):
                        continue
                    mtype = str(msg.get("type") or "")
                    if mtype == "mark:operation" and isinstance(msg.get("operation"), dict):
                        ops = self.apply_mark_payload({"operation": msg["operation"]})
                        for op in ops:
                            await self.broadcast({"type": "mark:operation", "operation": op}, exclude=ws)
                    elif mtype == "mark:style" and isinstance(msg.get("style"), dict):
                        saved = self.marks_store.record_style(msg["style"])
                        await self.broadcast({"type": "mark:style", "style": saved}, exclude=ws)
                    elif mtype == "mark:tool" and isinstance(msg.get("tool"), dict):
                        saved = self.marks_store.record_tool(msg["tool"])
                        await self.broadcast({"type": "mark:tool", "tool": saved}, exclude=ws)
                    elif mtype == "item:put" and isinstance(msg.get("item"), dict):
                        item = self._put_board_item(msg["item"])
                        await self.broadcast({"type": "item:put", "item": item}, exclude=ws)
                    elif mtype == "item:remove" and isinstance(msg.get("id"), str):
                        self.board_store.remove(msg["id"])
                        self._recipe_trees.pop(msg["id"], None)
                        await self.broadcast({"type": "item:remove", "id": msg["id"]}, exclude=ws)
                    elif mtype in ("interactive", "screen:improve", "screen:action"):
                        await self.broadcast(msg, exclude=ws)
            except WebSocketDisconnect:
                pass
            finally:
                self._ws_clients.discard(ws)

        return Starlette(
            routes=[
                Route("/", get_index, methods=["GET"]),
                Route("/screen-layer-host.html", get_index, methods=["GET"]),
                Route("/screen-layer-host.js", get_js, methods=["GET"]),
                Route("/screen-layer-host.css", get_css, methods=["GET"]),
                Route("/api/state", get_state, methods=["GET"]),
                Route("/api/marks", post_marks, methods=["POST"]),
                Route("/api/styles", post_styles, methods=["POST"]),
                Route("/api/tools", post_tools, methods=["POST"]),
                Route("/api/items", handle_items, methods=["GET", "POST", "DELETE"]),
                Route("/api/items/{item_id:path}", handle_item_by_id, methods=["PATCH", "DELETE"]),
                Route("/api/layers", handle_layers, methods=["GET", "POST", "PATCH", "DELETE"]),
                Route("/api/screens/patch", post_screens_patch, methods=["POST"]),
                Route("/api/screens/revert", post_screens_revert, methods=["POST"]),
                WebSocketRoute("/ws", ws_endpoint),
            ]
        )

    # ---------------------------------------------------------------- lifecycle

    async def start(self) -> str:
        """Start the loopback HTTP+WebSocket server on this event loop and publish its URL."""
        if self._server_task is not None and not self._server_task.done():
            return self.url
        self.port = _pick_free_port(self.host, self.preferred_port)
        config = uvicorn.Config(
            self.app,
            host=self.host,
            port=self.port,
            log_level="warning",
            access_log=False,
            ws="websockets-sansio",
        )
        self._server = uvicorn.Server(config)
        self._server.install_signal_handlers = lambda: None  # type: ignore[method-assign]
        self._server_task = asyncio.create_task(self._server.serve())

        for _ in range(100):
            if self._server.started:
                break
            if self._server_task.done():
                exc = self._server_task.exception()
                raise RuntimeError(f"screen-layer bridge failed to start: {exc}")
            await asyncio.sleep(0.02)

        self.url_file.parent.mkdir(parents=True, exist_ok=True)
        self.url_file.write_text(self.url + "\n", encoding="utf-8")
        return self.url

    async def stop(self) -> None:
        if self._server is not None:
            self._server.should_exit = True
        if self._server_task is not None:
            try:
                async with asyncio.timeout(3.0):
                    await self._server_task
            except Exception:
                self._server_task.cancel()
            self._server_task = None
        self._server = None
        try:
            if self.url_file.is_file():
                self.url_file.unlink()
        except OSError:
            pass
