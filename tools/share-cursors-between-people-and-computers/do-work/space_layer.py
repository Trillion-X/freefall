"""Universal Actor Space Layer store, fail-closed ACL gate, lens filtering, and BLAKE3 sync.

Enables N people x M spaces x K AI agents (and any other actor) to share live interactive
screen layers, cursors, and placed items across computers.

Architectural invariants:
- Every actor (person, AI, script) is the same kind of actor: `actor_kind` and `made_by`
  are recorded facts, never authorization branches.
- Fail-closed ACL mirroring `tools/space-members/read-data/member-now.mjs`: any actor
  without an active grant in `space_id` is refused on both reads and writes.
- Role separation: `read-only` / `subscriber` actors can view 1-to-10,000 broadcast layers
  but can never write; `member` actors can project cursors/cards onto their own layer inside
  the shared space; `owner` actors hold full space write & moderation rights.
- Instant revocation: revoking an actor's grant immediately blocks subsequent reads/writes
  and hides that actor's layers from all views and exported snapshots.
- Content-addressed BLAKE3 sync (`1f:<hex>`, matching `sync.py`): tampered bytes are refused
  before parsing, and multi-computer merges resolve conflicts deterministically via
  Last-Writer-Wins per `(space_id, layer_id, item_id)`.
"""

from __future__ import annotations

import copy
import json
import os
import platform
import sqlite3
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

import blake3

SNAPSHOT_KIND = "space-layer-snapshot-v1"
REF_SUFFIX = ".ref"

READ_ONLY_ROLES = frozenset({"read-only", "subscriber", "viewer"})
WRITE_ROLES = frozenset({"owner", "member"})
VALID_ROLES = READ_ONLY_ROLES | WRITE_ROLES
VALID_STATES = frozenset({"member", "lapsed", "left", "removed", "revoked", "none"})
KNOWN_JOIN_KEYS = frozenset({"free", "invited", "access"})


class SpaceAccessError(PermissionError):
    """Raised when a fail-closed space ACL check refuses an actor."""

    def __init__(self, message: str, *, code: str = "refused", state: str = "none") -> None:
        super().__init__(message)
        self.code = code
        self.state = state


def this_computer() -> str:
    return os.environ.get("CURSOR_COMPUTER") or platform.node() or "unknown-computer"


def identity_of(data: bytes) -> str:
    """Content identity in Trillion's canonical `1f:<blake3-hex>` form."""
    return "1f:" + blake3.blake3(data).hexdigest()


def snapshot_name(space_id: str, computer: str) -> str:
    return f"space-layer:{space_id}:{computer}"


def _require_non_empty(value: Any, field_name: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{field_name} must be a non-empty string")
    return value.strip()


def _normalize_role(role: str) -> str:
    if not isinstance(role, str) or not role.strip():
        return ""
    r = role.strip().lower()
    if r == "readonly":
        return "read-only"
    return r


def _evaluate_join_rows(
    join_rows: Iterable[dict[str, Any]] | None,
    *,
    invited: bool,
    held_access: Iterable[str],
) -> tuple[bool, str | None]:
    """Mirror `tools/space-members/read-data/member-now.mjs` join-row admission (fail-closed)."""
    rows = list(join_rows or [])
    if not rows:
        # Invitation-only fallback when a space specifies no join rows.
        return (True, "invited") if invited else (False, None)
    held_set = {str(a) for a in held_access}
    for row in rows:
        if not isinstance(row, dict):
            continue
        active_keys = [k for k in row if row[k] is not None and row[k] is not False]
        if len(active_keys) != 1:
            continue
        key = active_keys[0]
        if key not in KNOWN_JOIN_KEYS:
            # Unknown join rule key fails closed (admits nobody).
            continue
        val = row[key]
        if key == "free" and val is True:
            return True, "free"
        if key == "invited" and val is True and invited:
            return True, "invited"
        if key == "access" and isinstance(val, str) and val.strip() and val in held_set:
            return True, f"access:{val}"
    return False, None


@dataclass(slots=True)
class LayerGrant:
    """Membership & role grant for one actor in one space."""

    space_id: str
    actor_id: str
    role: str = "member"
    actor_kind: str = "person"
    state: str = "member"
    invited: bool = True
    held_access: tuple[str, ...] = ()
    revoked_at: float | None = None
    expires_at: float | None = None
    granted_by: str | None = None
    updated_at: float = field(default_factory=time.time)

    def __post_init__(self) -> None:
        self.space_id = _require_non_empty(self.space_id, "space_id")
        self.actor_id = _require_non_empty(self.actor_id, "actor_id")
        self.actor_kind = _require_non_empty(self.actor_kind, "actor_kind")
        self.role = _normalize_role(self.role)
        self.state = str(self.state).strip().lower() if self.state is not None else "none"
        self.held_access = tuple(str(a) for a in (self.held_access or ()))

    def member_now(
        self,
        *,
        now: float | None = None,
        space_owner: str | None = None,
        space_join_rows: list[dict[str, Any]] | None = None,
    ) -> tuple[bool, str, str | None]:
        """Return `(is_member, state, reason)` mirroring `space-members/read-data/member-now.mjs`."""
        ts = time.time() if now is None else float(now)
        if self.state == "left":
            return False, "left", f"{self.actor_id} left space {self.space_id}"
        if self.state in ("removed", "revoked"):
            return False, self.state, f"{self.actor_id} was removed from space {self.space_id}"
        if self.state != "member":
            return False, "none", f"{self.actor_id} is not an active member of space {self.space_id}"
        if self.revoked_at is not None and self.revoked_at <= ts:
            return False, "revoked", f"{self.actor_id} grant was revoked for space {self.space_id}"
        if self.expires_at is not None and self.expires_at <= ts:
            return False, "lapsed", f"{self.actor_id} grant expired for space {self.space_id}"
        if self.role not in VALID_ROLES:
            return False, "none", f"unknown role {self.role!r} refused (fail-closed)"
        if self.role == "owner" or (space_owner is not None and self.actor_id == space_owner):
            return True, "member", None
        if space_join_rows is not None:
            admitted, _ = _evaluate_join_rows(
                space_join_rows,
                invited=bool(self.invited),
                held_access=self.held_access,
            )
            if not admitted:
                return False, "lapsed", f"{self.actor_id} no longer satisfies join rules for space {self.space_id}"
        return True, "member", None

    def can_read(
        self,
        *,
        now: float | None = None,
        space_owner: str | None = None,
        space_join_rows: list[dict[str, Any]] | None = None,
    ) -> bool:
        ok, _, _ = self.member_now(now=now, space_owner=space_owner, space_join_rows=space_join_rows)
        return ok and self.role in VALID_ROLES

    def can_write(
        self,
        *,
        now: float | None = None,
        space_owner: str | None = None,
        space_join_rows: list[dict[str, Any]] | None = None,
    ) -> bool:
        ok, _, _ = self.member_now(now=now, space_owner=space_owner, space_join_rows=space_join_rows)
        return ok and self.role in WRITE_ROLES

    def to_dict(self) -> dict[str, Any]:
        return {
            "space_id": self.space_id,
            "actor_id": self.actor_id,
            "actor_kind": self.actor_kind,
            "role": self.role,
            "state": self.state,
            "invited": self.invited,
            "held_access": list(self.held_access),
            "revoked_at": self.revoked_at,
            "expires_at": self.expires_at,
            "granted_by": self.granted_by,
            "updated_at": self.updated_at,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LayerGrant:
        return cls(
            space_id=data["space_id"],
            actor_id=data["actor_id"],
            role=data.get("role", "member"),
            actor_kind=data.get("actor_kind", "person"),
            state=data.get("state", "member"),
            invited=bool(data.get("invited", True)),
            held_access=tuple(data.get("held_access") or ()),
            revoked_at=data.get("revoked_at"),
            expires_at=data.get("expires_at"),
            granted_by=data.get("granted_by"),
            updated_at=float(data.get("updated_at", time.time())),
        )


@dataclass(slots=True)
class LayerItem:
    """One live cursor or placed screen item on an actor's layer inside a shared space."""

    item_id: str
    space_id: str
    layer_id: str
    actor_id: str
    actor_kind: str
    made_by: str
    computer: str
    kind: str
    payload: dict[str, Any] = field(default_factory=dict)
    expires_at: float | None = None
    updated_at: float = field(default_factory=time.time)
    version: int = 1
    hidden: bool = False
    deleted: bool = False

    def __post_init__(self) -> None:
        self.item_id = _require_non_empty(self.item_id, "item_id")
        self.space_id = _require_non_empty(self.space_id, "space_id")
        self.layer_id = _require_non_empty(self.layer_id, "layer_id")
        self.actor_id = _require_non_empty(self.actor_id, "actor_id")
        self.actor_kind = _require_non_empty(self.actor_kind, "actor_kind")
        self.made_by = _require_non_empty(self.made_by, "made_by")
        self.computer = _require_non_empty(self.computer, "computer")
        self.kind = _require_non_empty(self.kind, "kind")
        if not isinstance(self.payload, dict):
            raise ValueError("payload must be a dict")
        self.payload = copy.deepcopy(self.payload)
        self.expires_at = None if self.expires_at is None else float(self.expires_at)
        self.updated_at = float(self.updated_at)
        self.version = int(self.version)
        self.hidden = bool(self.hidden)
        self.deleted = bool(self.deleted)

    @property
    def key(self) -> tuple[str, str, str]:
        return (self.space_id, self.layer_id, self.item_id)

    def lww_order(self) -> tuple[float, int, str, str]:
        return (self.updated_at, self.version, self.computer, self.made_by)

    def is_expired(self, now: float | None = None) -> bool:
        if self.expires_at is None:
            return False
        ts = time.time() if now is None else float(now)
        return self.expires_at <= ts

    def to_dict(self) -> dict[str, Any]:
        return {
            "item_id": self.item_id,
            "space_id": self.space_id,
            "layer_id": self.layer_id,
            "actor_id": self.actor_id,
            "actor_kind": self.actor_kind,
            "made_by": self.made_by,
            "computer": self.computer,
            "kind": self.kind,
            "payload": copy.deepcopy(self.payload),
            "expires_at": self.expires_at,
            "updated_at": self.updated_at,
            "version": self.version,
            "hidden": self.hidden,
            "deleted": self.deleted,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LayerItem:
        return cls(
            item_id=data["item_id"],
            space_id=data["space_id"],
            layer_id=data["layer_id"],
            actor_id=data["actor_id"],
            actor_kind=data.get("actor_kind", "person"),
            made_by=data.get("made_by", data["actor_id"]),
            computer=data.get("computer", this_computer()),
            kind=data["kind"],
            payload=dict(data.get("payload") or {}),
            expires_at=data.get("expires_at"),
            updated_at=float(data.get("updated_at", time.time())),
            version=int(data.get("version", 1)),
            hidden=bool(data.get("hidden", False)),
            deleted=bool(data.get("deleted", False)),
        )


def _field(item: LayerItem | dict[str, Any], name: str, default: Any = None) -> Any:
    if isinstance(item, dict):
        return item.get(name, default)
    return getattr(item, name, default)


def filter_layers(
    items: Iterable[LayerItem | dict[str, Any]],
    actor_ids: Iterable[str] | None = None,
    space_ids: Iterable[str] | None = None,
    include_hidden: bool = False,
    *,
    layer_ids: Iterable[str] | None = None,
    kinds: Iterable[str] | None = None,
    include_expired: bool = False,
    include_deleted: bool = False,
    now: float | None = None,
) -> list[Any]:
    """Generic lens filter across actor layers, spaces, layer ids, kinds, hidden & expiry flags."""
    ts = time.time() if now is None else float(now)
    actor_set = set(actor_ids) if actor_ids is not None else None
    space_set = set(space_ids) if space_ids is not None else None
    layer_set = set(layer_ids) if layer_ids is not None else None
    kind_set = set(kinds) if kinds is not None else None

    out: list[Any] = []
    for item in items:
        if not include_deleted and bool(_field(item, "deleted", False)):
            continue
        if not include_hidden and bool(_field(item, "hidden", False)):
            continue
        expires_at = _field(item, "expires_at", None)
        if not include_expired and expires_at is not None and float(expires_at) <= ts:
            continue
        if space_set is not None and _field(item, "space_id") not in space_set:
            continue
        if layer_set is not None and _field(item, "layer_id") not in layer_set:
            continue
        if kind_set is not None and _field(item, "kind") not in kind_set:
            continue
        if actor_set is not None:
            actor_id = _field(item, "actor_id")
            made_by = _field(item, "made_by")
            if actor_id not in actor_set and made_by not in actor_set:
                continue
        out.append(item)
    return out


_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS space_configs (
  space_id TEXT PRIMARY KEY,
  owner TEXT,
  join_rows_json TEXT,
  title TEXT
);
CREATE TABLE IF NOT EXISTS layer_grants (
  space_id TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  data_json TEXT NOT NULL,
  PRIMARY KEY (space_id, actor_id)
);
CREATE TABLE IF NOT EXISTS layer_items (
  space_id TEXT NOT NULL,
  layer_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  data_json TEXT NOT NULL,
  PRIMARY KEY (space_id, layer_id, item_id)
);
"""


class SpaceLayer:
    """Universal Actor Space Layer store with fail-closed ACL enforcement and optional SQLite persistence."""

    def __init__(
        self,
        path: str | os.PathLike[str] | None = None,
        *,
        computer: str | None = None,
    ) -> None:
        self.computer = computer or this_computer()
        self._spaces: dict[str, dict[str, Any]] = {}
        self._grants: dict[tuple[str, str], LayerGrant] = {}
        self._items: dict[tuple[str, str, str], LayerItem] = {}
        self._db_path: Path | None = Path(path) if path is not None else None
        self._conn: sqlite3.Connection | None = None
        if self._db_path is not None:
            self._db_path.parent.mkdir(parents=True, exist_ok=True)
            self._conn = sqlite3.connect(self._db_path, timeout=5)
            self._conn.executescript(_SQLITE_SCHEMA)
            self._load_from_sqlite()

    def close(self) -> None:
        if self._conn is not None:
            self._conn.close()
            self._conn = None

    def _load_from_sqlite(self) -> None:
        assert self._conn is not None
        for space_id, owner, join_rows_json, title in self._conn.execute(
            "SELECT space_id, owner, join_rows_json, title FROM space_configs"
        ):
            self._spaces[space_id] = {
                "owner": owner,
                "join_rows": json.loads(join_rows_json) if join_rows_json else None,
                "title": title,
            }
        for (data_json,) in self._conn.execute("SELECT data_json FROM layer_grants"):
            g = LayerGrant.from_dict(json.loads(data_json))
            self._grants[(g.space_id, g.actor_id)] = g
        for (data_json,) in self._conn.execute("SELECT data_json FROM layer_items"):
            it = LayerItem.from_dict(json.loads(data_json))
            self._items[it.key] = it

    def _persist_space(self, space_id: str) -> None:
        if self._conn is None:
            return
        cfg = self._spaces[space_id]
        with self._conn:
            self._conn.execute(
                "INSERT INTO space_configs (space_id, owner, join_rows_json, title) VALUES (?, ?, ?, ?) "
                "ON CONFLICT(space_id) DO UPDATE SET owner=excluded.owner, join_rows_json=excluded.join_rows_json, title=excluded.title",
                (
                    space_id,
                    cfg.get("owner"),
                    json.dumps(cfg["join_rows"]) if cfg.get("join_rows") is not None else None,
                    cfg.get("title"),
                ),
            )

    def _persist_grant(self, grant: LayerGrant) -> None:
        if self._conn is None:
            return
        with self._conn:
            self._conn.execute(
                "INSERT INTO layer_grants (space_id, actor_id, data_json) VALUES (?, ?, ?) "
                "ON CONFLICT(space_id, actor_id) DO UPDATE SET data_json=excluded.data_json",
                (grant.space_id, grant.actor_id, json.dumps(grant.to_dict(), sort_keys=True)),
            )

    def _persist_item(self, item: LayerItem) -> None:
        if self._conn is None:
            return
        with self._conn:
            self._conn.execute(
                "INSERT INTO layer_items (space_id, layer_id, item_id, data_json) VALUES (?, ?, ?, ?) "
                "ON CONFLICT(space_id, layer_id, item_id) DO UPDATE SET data_json=excluded.data_json",
                (item.space_id, item.layer_id, item.item_id, json.dumps(item.to_dict(), sort_keys=True)),
            )

    # ---------------------------------------------------------------- space & grant ACL management
    def configure_space(
        self,
        space_id: str,
        *,
        owner: str | None = None,
        join_rows: list[dict[str, Any]] | None = None,
        title: str | None = None,
    ) -> dict[str, Any]:
        sid = _require_non_empty(space_id, "space_id")
        cfg = {
            "owner": owner,
            "join_rows": copy.deepcopy(join_rows) if join_rows is not None else None,
            "title": title or sid,
        }
        self._spaces[sid] = cfg
        self._persist_space(sid)
        return copy.deepcopy(cfg)

    def grant(self, grant: LayerGrant | dict[str, Any], *, now: float | None = None) -> LayerGrant:
        """Install or update a membership grant for an actor in a space."""
        g = LayerGrant.from_dict(grant) if isinstance(grant, dict) else copy.deepcopy(grant)
        if now is not None:
            g.updated_at = float(now)
        self._grants[(g.space_id, g.actor_id)] = g
        self._persist_grant(g)
        return copy.deepcopy(g)

    def revoke(
        self,
        space_id: str,
        actor_id: str,
        *,
        state: str = "revoked",
        now: float | None = None,
    ) -> bool:
        """Immediately revoke an actor's grant in `space_id`, hiding all their layers at once."""
        ts = time.time() if now is None else float(now)
        key = (space_id, actor_id)
        existing = self._grants.get(key)
        if existing is None:
            return False
        existing.state = state if state in ("revoked", "removed", "left") else "revoked"
        existing.revoked_at = ts
        existing.updated_at = ts
        self._persist_grant(existing)
        return True

    def get_grant(self, space_id: str, actor_id: str) -> LayerGrant | None:
        g = self._grants.get((space_id, actor_id))
        return copy.deepcopy(g) if g is not None else None

    def list_grants(
        self,
        space_id: str | None = None,
        *,
        active_only: bool = False,
        now: float | None = None,
    ) -> list[LayerGrant]:
        out: list[LayerGrant] = []
        for g in self._grants.values():
            if space_id is not None and g.space_id != space_id:
                continue
            if active_only:
                cfg = self._spaces.get(g.space_id, {})
                if not g.can_read(
                    now=now,
                    space_owner=cfg.get("owner"),
                    space_join_rows=cfg.get("join_rows"),
                ):
                    continue
            out.append(copy.deepcopy(g))
        return sorted(out, key=lambda x: (x.space_id, x.actor_id))

    def check_access(
        self,
        space_id: str,
        actor_id: str,
        *,
        write: bool = False,
        now: float | None = None,
    ) -> LayerGrant:
        """Fail-closed membership check mirroring `space-members/read-data/member-now.mjs`."""
        sid = _require_non_empty(space_id, "space_id")
        aid = _require_non_empty(actor_id, "actor_id")
        grant = self._grants.get((sid, aid))
        if grant is None:
            raise SpaceAccessError(
                f"actor {aid!r} has no membership grant in space {sid!r}",
                code="no_grant",
                state="none",
            )
        cfg = self._spaces.get(sid, {})
        ok, state, reason = grant.member_now(
            now=now,
            space_owner=cfg.get("owner"),
            space_join_rows=cfg.get("join_rows"),
        )
        if not ok:
            raise SpaceAccessError(
                reason or f"actor {aid!r} refused for space {sid!r} ({state})",
                code="inactive_grant",
                state=state,
            )
        if write and not grant.can_write(
            now=now,
            space_owner=cfg.get("owner"),
            space_join_rows=cfg.get("join_rows"),
        ):
            raise SpaceAccessError(
                f"actor {aid!r} holds role {grant.role!r} in space {sid!r}; write refused",
                code="read_only",
                state="member",
            )
        return grant

    def _actor_has_active_membership(self, space_id: str, actor_id: str, *, now: float | None = None) -> bool:
        grant = self._grants.get((space_id, actor_id))
        if grant is None:
            return False
        cfg = self._spaces.get(space_id, {})
        return grant.can_read(
            now=now,
            space_owner=cfg.get("owner"),
            space_join_rows=cfg.get("join_rows"),
        )

    # ---------------------------------------------------------------- item publishing & querying
    def publish(
        self,
        item: LayerItem | dict[str, Any],
        *,
        requester_actor_id: str | None = None,
        now: float | None = None,
    ) -> LayerItem:
        """Publish (upsert) a cursor or placed screen item onto an actor's layer inside a space."""
        ts = time.time() if now is None else float(now)
        if isinstance(item, dict):
            raw = dict(item)
            raw.setdefault("computer", self.computer)
            raw.setdefault("updated_at", ts)
            candidate = LayerItem.from_dict(raw)
        else:
            candidate = copy.deepcopy(item)
            if now is not None:
                candidate.updated_at = ts

        requester = requester_actor_id or candidate.actor_id
        grant = self.check_access(candidate.space_id, requester, write=True, now=ts)
        if grant.role != "owner" and candidate.actor_id != requester:
            raise SpaceAccessError(
                f"member {requester!r} may only publish to their own actor layer, not {candidate.actor_id!r}",
                code="layer_ownership",
                state="member",
            )

        existing = self._items.get(candidate.key)
        if existing is not None and candidate.version <= existing.version and now is None:
            candidate.version = existing.version + 1
        elif existing is not None and candidate.version == existing.version and candidate.updated_at >= existing.updated_at:
            candidate.version = existing.version + 1

        self._items[candidate.key] = candidate
        self._persist_item(candidate)
        return copy.deepcopy(candidate)

    def remove_item(
        self,
        space_id: str,
        layer_id: str,
        item_id: str,
        *,
        requester_actor_id: str,
        now: float | None = None,
    ) -> bool:
        """Mark an item deleted (tombstone) so removals sync cleanly across computers."""
        ts = time.time() if now is None else float(now)
        grant = self.check_access(space_id, requester_actor_id, write=True, now=ts)
        key = (space_id, layer_id, item_id)
        existing = self._items.get(key)
        if existing is None or existing.deleted:
            return False
        if grant.role != "owner" and existing.actor_id != requester_actor_id:
            raise SpaceAccessError(
                f"member {requester_actor_id!r} cannot remove item owned by {existing.actor_id!r}",
                code="layer_ownership",
                state="member",
            )
        existing.deleted = True
        existing.updated_at = max(ts, existing.updated_at)
        existing.version += 1
        self._persist_item(existing)
        return True

    def set_layer_hidden(
        self,
        space_id: str,
        layer_id: str,
        hidden: bool,
        *,
        requester_actor_id: str,
        now: float | None = None,
    ) -> int:
        """Toggle visibility of all items on `layer_id` inside `space_id`."""
        ts = time.time() if now is None else float(now)
        grant = self.check_access(space_id, requester_actor_id, write=True, now=ts)
        changed = 0
        for item in self._items.values():
            if item.space_id != space_id or item.layer_id != layer_id or item.deleted:
                continue
            if grant.role != "owner" and item.actor_id != requester_actor_id:
                raise SpaceAccessError(
                    f"member {requester_actor_id!r} cannot toggle layer owned by {item.actor_id!r}",
                    code="layer_ownership",
                    state="member",
                )
            item.hidden = bool(hidden)
            item.updated_at = max(ts, item.updated_at)
            item.version += 1
            self._persist_item(item)
            changed += 1
        return changed

    def read_space(
        self,
        space_id: str,
        *,
        requester_actor_id: str,
        actor_ids: Iterable[str] | None = None,
        layer_ids: Iterable[str] | None = None,
        kinds: Iterable[str] | None = None,
        include_hidden: bool = False,
        include_expired: bool = False,
        now: float | None = None,
    ) -> list[LayerItem]:
        """Fail-closed read of visible items in `space_id`; revoked actors' layers are hidden immediately."""
        ts = time.time() if now is None else float(now)
        self.check_access(space_id, requester_actor_id, write=False, now=ts)

        active_items: list[LayerItem] = []
        for item in self._items.values():
            if item.space_id != space_id:
                continue
            # Instant revoke enforcement: if the item's owner no longer holds an active grant, hide immediately.
            if not self._actor_has_active_membership(space_id, item.actor_id, now=ts):
                continue
            active_items.append(copy.deepcopy(item))

        filtered = filter_layers(
            active_items,
            actor_ids=actor_ids,
            space_ids=[space_id],
            include_hidden=include_hidden,
            layer_ids=layer_ids,
            kinds=kinds,
            include_expired=include_expired,
            now=ts,
        )
        return sorted(filtered, key=lambda x: (x.space_id, x.layer_id, x.item_id))

    def read_spaces(
        self,
        space_ids: Iterable[str],
        *,
        requester_actor_id: str,
        actor_ids: Iterable[str] | None = None,
        layer_ids: Iterable[str] | None = None,
        kinds: Iterable[str] | None = None,
        include_hidden: bool = False,
        include_expired: bool = False,
        now: float | None = None,
    ) -> list[LayerItem]:
        """Read across M spaces for one actor, failing closed on any unauthorized space."""
        ts = time.time() if now is None else float(now)
        combined: list[LayerItem] = []
        for sid in space_ids:
            combined.extend(
                self.read_space(
                    sid,
                    requester_actor_id=requester_actor_id,
                    actor_ids=actor_ids,
                    layer_ids=layer_ids,
                    kinds=kinds,
                    include_hidden=include_hidden,
                    include_expired=include_expired,
                    now=ts,
                )
            )
        return sorted(combined, key=lambda x: (x.space_id, x.layer_id, x.item_id))

    def _raw_space_items_for_snapshot(
        self,
        space_id: str,
        *,
        include_tombstones: bool = True,
        now: float | None = None,
    ) -> list[LayerItem]:
        ts = time.time() if now is None else float(now)
        items: list[LayerItem] = []
        for item in self._items.values():
            if item.space_id != space_id:
                continue
            if not self._actor_has_active_membership(space_id, item.actor_id, now=ts):
                continue
            if not include_tombstones and item.deleted:
                continue
            items.append(copy.deepcopy(item))
        return sorted(items, key=lambda x: (x.space_id, x.layer_id, x.item_id))

    def _merge_lww_item(self, incoming: LayerItem) -> bool:
        """Apply incoming item if it wins LWW order over the local copy. Returns True if applied."""
        existing = self._items.get(incoming.key)
        if existing is None or incoming.lww_order() > existing.lww_order():
            self._items[incoming.key] = copy.deepcopy(incoming)
            self._persist_item(incoming)
            return True
        return False


def export_space_layer_snapshot(
    store: SpaceLayer,
    space_id: str,
    *,
    requester_actor_id: str,
    outbox: str | os.PathLike[str] | None = None,
    include_tombstones: bool = True,
    now: float | None = None,
) -> dict[str, Any]:
    """Export a BLAKE3 content-addressed sync bundle for `space_id`.

    Fail-closed: requester must hold an active grant in `space_id`.
    If `outbox` is given, writes the blob `<identity>` and pointer `<name>.ref` atomically
    (mirroring `sync.py`).
    """
    ts = time.time() if now is None else float(now)
    store.check_access(space_id, requester_actor_id, write=False, now=ts)
    items = store._raw_space_items_for_snapshot(space_id, include_tombstones=include_tombstones, now=ts)
    doc = {
        "kind": SNAPSHOT_KIND,
        "space_id": space_id,
        "computer": store.computer,
        "exported_by": requester_actor_id,
        "exported_at": round(ts, 6),
        "items": [it.to_dict() for it in items],
    }
    payload_str = json.dumps(doc, sort_keys=True, separators=(",", ":"))
    payload_bytes = payload_str.encode("utf-8")
    ident = identity_of(payload_bytes)
    name = snapshot_name(space_id, store.computer)

    if outbox is not None:
        out_dir = Path(outbox)
        out_dir.mkdir(parents=True, exist_ok=True)
        ref = out_dir / (name + REF_SUFFIX)
        previous = ref.read_text(encoding="utf-8").strip() if ref.exists() else None
        blob = out_dir / ident
        if not blob.exists():
            tmp = out_dir / (ident + ".tmp")
            tmp.write_bytes(payload_bytes)
            os.replace(tmp, blob)
        tmp_ref = out_dir / (name + REF_SUFFIX + ".tmp")
        tmp_ref.write_text(ident, encoding="utf-8")
        os.replace(tmp_ref, ref)
        if previous and previous != ident and (out_dir / previous).exists():
            (out_dir / previous).unlink()

    return {
        "kind": SNAPSHOT_KIND,
        "name": name,
        "space_id": space_id,
        "computer": store.computer,
        "identity": ident,
        "bytes": len(payload_bytes),
        "item_count": len(items),
        "payload": payload_str,
    }


def take_space_layer_snapshot(source: str | os.PathLike[str], name: str) -> dict[str, Any] | None:
    """Read a named space-layer snapshot from `source` and verify its BLAKE3 identity."""
    src = Path(source)
    ref = src / (name + REF_SUFFIX)
    if not ref.exists():
        return None
    ident = ref.read_text(encoding="utf-8").strip()
    blob = src / ident
    if not blob.exists():
        return None
    data = blob.read_bytes()
    if identity_of(data) != ident:
        raise ValueError(f"{name}: snapshot bytes at {ident} do not match BLAKE3 identity; refused")
    payload_str = data.decode("utf-8")
    doc = json.loads(payload_str)
    return {
        "kind": doc.get("kind"),
        "name": name,
        "space_id": doc.get("space_id"),
        "computer": doc.get("computer"),
        "identity": ident,
        "bytes": len(data),
        "item_count": len(doc.get("items") or []),
        "payload": payload_str,
    }


def merge_space_layer_snapshot(
    store: SpaceLayer,
    snapshot: dict[str, Any] | bytes,
    *,
    requester_actor_id: str,
    expected_identity: str | None = None,
    now: float | None = None,
) -> dict[str, Any]:
    """Verify BLAKE3 identity and merge a snapshot into `store` using conflict-safe LWW.

    Fail-closed checks:
    1. Exact BLAKE3 hash verification before trusting any item (tampered bundles raise ValueError).
    2. Document kind must equal `space-layer-snapshot-v1`.
    3. `requester_actor_id` must hold an active grant in `space_id`.
    4. Every incoming item's `actor_id` must hold an active write grant in `space_id`
       (items from strangers, read-only subscribers, or revoked actors are rejected).
    """
    ts = time.time() if now is None else float(now)

    if isinstance(snapshot, bytes):
        if not expected_identity:
            raise ValueError("expected_identity is required when merging raw snapshot bytes")
        payload_bytes = snapshot
        claimed_identity = expected_identity
    elif isinstance(snapshot, dict):
        claimed_identity = expected_identity or snapshot.get("identity")
        if not isinstance(claimed_identity, str) or not claimed_identity.startswith("1f:"):
            raise ValueError("snapshot missing valid BLAKE3 identity (`1f:<hex>`); refused")
        raw_payload = snapshot.get("payload")
        if isinstance(raw_payload, bytes):
            payload_bytes = raw_payload
        elif isinstance(raw_payload, str):
            payload_bytes = raw_payload.encode("utf-8")
        else:
            raise ValueError("snapshot missing canonical payload; refused")
    else:
        raise ValueError("snapshot must be a bundle dict or raw bytes")

    actual_identity = identity_of(payload_bytes)
    if actual_identity != claimed_identity:
        raise ValueError(
            f"snapshot identity mismatch (expected {claimed_identity}, got {actual_identity}); refused"
        )

    doc = json.loads(payload_bytes.decode("utf-8"))
    if not isinstance(doc, dict) or doc.get("kind") != SNAPSHOT_KIND:
        raise ValueError(f"not a {SNAPSHOT_KIND} document; refused")

    space_id = _require_non_empty(doc.get("space_id"), "space_id")
    if isinstance(snapshot, dict) and snapshot.get("space_id") and snapshot["space_id"] != space_id:
        raise ValueError("snapshot envelope space_id does not match signed payload; refused")

    # Requester must be an active member (read or write) of this space to replicate into it.
    store.check_access(space_id, requester_actor_id, write=False, now=ts)

    applied = 0
    skipped_older = 0
    rejected_unauthorized = 0

    for raw_item in doc.get("items") or []:
        incoming = LayerItem.from_dict(raw_item)
        if incoming.space_id != space_id:
            rejected_unauthorized += 1
            continue
        try:
            store.check_access(space_id, incoming.actor_id, write=True, now=ts)
        except SpaceAccessError:
            rejected_unauthorized += 1
            continue
        if store._merge_lww_item(incoming):
            applied += 1
        else:
            skipped_older += 1

    return {
        "space_id": space_id,
        "identity": actual_identity,
        "computer": doc.get("computer"),
        "applied": applied,
        "skipped_older": skipped_older,
        "rejected_unauthorized": rejected_unauthorized,
    }


__all__ = [
    "KNOWN_JOIN_KEYS",
    "LayerGrant",
    "LayerItem",
    "READ_ONLY_ROLES",
    "REF_SUFFIX",
    "SNAPSHOT_KIND",
    "SpaceAccessError",
    "SpaceLayer",
    "VALID_ROLES",
    "VALID_STATES",
    "WRITE_ROLES",
    "export_space_layer_snapshot",
    "filter_layers",
    "identity_of",
    "merge_space_layer_snapshot",
    "snapshot_name",
    "take_space_layer_snapshot",
    "this_computer",
]
