"""Append-only board & placed-item store for Python runtimes.

Replaces ad-hoc text-only placed items with canonical board items carrying:
``id``, ``kind``, ``renderer_owner``, ``renderer``, ``layer_path``, ``made_by``,
``x``, ``y``, ``width``, ``height``, ``title``, ``data``, ``selected``, ``z_index``.

Reads open DATA item-kind descriptors from ``../read-data/item-kinds.json`` (zero
hardcoded ``if kind == ...`` switches; unknown kinds fall back to ``link-card``).
"""

from __future__ import annotations

import copy
import json
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

ITEM_KINDS_PATH = Path(__file__).resolve().parent.parent / "read-data" / "item-kinds.json"


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def _new_id(prefix: str = "item") -> str:
    return f"{prefix}:{uuid.uuid4().hex[:12]}"


def load_item_kinds(path: Path = ITEM_KINDS_PATH) -> Dict[str, Any]:
    with path.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def resolve_item_kind(kind: str, registry: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    reg = registry if registry is not None else load_item_kinds()
    by_kind = {
        str(row["kind"]).strip().lower(): row
        for row in reg.get("kinds", [])
        if isinstance(row, dict) and row.get("kind")
    }
    key = str(kind or "").strip().lower()
    if key in by_kind:
        return {**copy.deepcopy(by_kind[key]), "matched": True}
    fallback = copy.deepcopy(reg.get("fallback", {"kind": "url", "renderer_owner": "link-card", "renderer": "link-card"}))
    fallback["requested_kind"] = key or None
    fallback["matched"] = False
    return fallback


class SpaceBoardStore:
    """Append-only placed-item store speaking ``put``, ``move``, ``resize``, ``select``, ``remove``, ``list``."""

    def __init__(
        self,
        store_dir: Optional[Path | str] = None,
        *,
        item_kinds_path: Path = ITEM_KINDS_PATH,
    ) -> None:
        self.store_dir = Path(store_dir) if store_dir is not None else None
        self._kinds_registry = load_item_kinds(item_kinds_path)
        self._events: List[Dict[str, Any]] = []
        self._items: Dict[str, Dict[str, Any]] = {}
        self._z_counter = 0

        if self.store_dir is not None:
            self.store_dir.mkdir(parents=True, exist_ok=True)
            self._load_existing()

    def _log_path(self) -> Optional[Path]:
        if self.store_dir is None:
            return None
        return self.store_dir / "board-events.jsonl"

    def _append_event(self, event: Dict[str, Any]) -> None:
        self._events.append(event)
        path = self._log_path()
        if path is not None:
            with path.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(event, separators=(",", ":"), ensure_ascii=False) + "\n")

    def _apply_event(self, event: Dict[str, Any]) -> None:
        op = event.get("op")
        item_id = str(event.get("id") or "")
        if op == "put":
            item = copy.deepcopy(event["item"])
            self._items[item["id"]] = item
            z = item.get("z_index", 0)
            if isinstance(z, int) and z > self._z_counter:
                self._z_counter = z
        elif op == "move" and item_id in self._items:
            self._items[item_id]["x"] = float(event["x"])
            self._items[item_id]["y"] = float(event["y"])
            self._items[item_id]["updated_at"] = event.get("at")
        elif op == "resize" and item_id in self._items:
            self._items[item_id]["width"] = float(event["width"])
            self._items[item_id]["height"] = float(event["height"])
            self._items[item_id]["updated_at"] = event.get("at")
        elif op == "select":
            selected_ids = set(event.get("selected_ids") or [])
            for iid, row in self._items.items():
                row["selected"] = iid in selected_ids
                if iid in selected_ids:
                    self._z_counter += 1
                    row["z_index"] = self._z_counter
        elif op == "patch_data" and item_id in self._items:
            existing = self._items[item_id].get("data")
            if isinstance(existing, dict) and isinstance(event.get("data"), dict):
                merged = copy.deepcopy(existing)
                merged.update(copy.deepcopy(event["data"]))
                self._items[item_id]["data"] = merged
            else:
                self._items[item_id]["data"] = copy.deepcopy(event.get("data"))
            self._items[item_id]["updated_at"] = event.get("at")
        elif op == "remove" and item_id in self._items:
            del self._items[item_id]

    def _load_existing(self) -> None:
        path = self._log_path()
        if path is None or not path.exists():
            return
        with path.open("r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                    if isinstance(ev, dict):
                        self._events.append(ev)
                        self._apply_event(ev)
                except json.JSONDecodeError:
                    continue

    def put(
        self,
        *,
        kind: str,
        x: float = 120.0,
        y: float = 120.0,
        width: Optional[float] = None,
        height: Optional[float] = None,
        data: Any = None,
        title: Optional[str] = None,
        layer_path: str = "/default",
        made_by: str = "actor:unknown",
        item_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        descriptor = resolve_item_kind(kind, self._kinds_registry)
        default_size = descriptor.get("default_size") or {"width": 360, "height": 240}
        now = _now_iso()
        self._z_counter += 1
        iid = str(item_id or _new_id("item"))
        item: Dict[str, Any] = {
            "id": iid,
            "kind": str(kind or descriptor.get("kind") or "url"),
            "renderer_owner": descriptor["renderer_owner"],
            "renderer": descriptor["renderer"],
            "supports_improve": bool(descriptor.get("supports_improve", False)),
            "layer_path": str(layer_path),
            "made_by": str(made_by),
            "title": str(title) if title is not None else descriptor.get("label", str(kind)),
            "x": float(x),
            "y": float(y),
            "width": float(width if width is not None else default_size.get("width", 360)),
            "height": float(height if height is not None else default_size.get("height", 240)),
            "data": copy.deepcopy(data if data is not None else {}),
            "selected": False,
            "z_index": self._z_counter,
            "created_at": now,
            "updated_at": now,
        }
        ev = {"op": "put", "id": iid, "at": now, "made_by": made_by, "item": item}
        self._append_event(ev)
        self._apply_event(ev)
        return copy.deepcopy(self._items[iid])

    def move(self, item_id: str, x: float, y: float, *, made_by: Optional[str] = None) -> Dict[str, Any]:
        if item_id not in self._items:
            raise KeyError(f"Unknown board item: {item_id}")
        ev = {"op": "move", "id": item_id, "x": float(x), "y": float(y), "at": _now_iso(), "made_by": made_by}
        self._append_event(ev)
        self._apply_event(ev)
        return copy.deepcopy(self._items[item_id])

    def resize(self, item_id: str, width: float, height: float, *, made_by: Optional[str] = None) -> Dict[str, Any]:
        if item_id not in self._items:
            raise KeyError(f"Unknown board item: {item_id}")
        w = max(80.0, float(width))
        h = max(60.0, float(height))
        ev = {"op": "resize", "id": item_id, "width": w, "height": h, "at": _now_iso(), "made_by": made_by}
        self._append_event(ev)
        self._apply_event(ev)
        return copy.deepcopy(self._items[item_id])

    def select(self, item_ids: Optional[List[str]] = None, *, made_by: Optional[str] = None) -> List[str]:
        valid = [iid for iid in (item_ids or []) if iid in self._items]
        ev = {"op": "select", "selected_ids": valid, "at": _now_iso(), "made_by": made_by}
        self._append_event(ev)
        self._apply_event(ev)
        return valid

    def patch_data(self, item_id: str, data: Any, *, made_by: Optional[str] = None) -> Dict[str, Any]:
        if item_id not in self._items:
            raise KeyError(f"Unknown board item: {item_id}")
        ev = {"op": "patch_data", "id": item_id, "data": copy.deepcopy(data), "at": _now_iso(), "made_by": made_by}
        self._append_event(ev)
        self._apply_event(ev)
        return copy.deepcopy(self._items[item_id])

    def remove(self, item_id: str, *, made_by: Optional[str] = None) -> bool:
        if item_id not in self._items:
            return False
        ev = {"op": "remove", "id": item_id, "at": _now_iso(), "made_by": made_by}
        self._append_event(ev)
        self._apply_event(ev)
        return True

    def get(self, item_id: str) -> Optional[Dict[str, Any]]:
        item = self._items.get(item_id)
        return copy.deepcopy(item) if item is not None else None

    def list(self, *, layer_path: Optional[str] = None, kind: Optional[str] = None) -> List[Dict[str, Any]]:
        rows = list(self._items.values())
        if layer_path is not None:
            rows = [r for r in rows if r.get("layer_path") == layer_path]
        if kind is not None:
            rows = [r for r in rows if r.get("kind") == kind]
        rows.sort(key=lambda r: (r.get("z_index", 0), r.get("id", "")))
        return copy.deepcopy(rows)

    def events(self) -> List[Dict[str, Any]]:
        return copy.deepcopy(self._events)
