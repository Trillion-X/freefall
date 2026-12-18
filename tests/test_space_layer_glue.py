"""Tests for V80-2 thin multiplayer space-layer & gesture-binding glue in xdive.

Verifies:
1. `brain_tools.json` declares `share-cursors-between-people-and-computers` as
   `"from": "registry"` including `do-work/space_layer.py`, `do-work/gesture_tracker.py`,
   and `read-data/default-gestures.json`.
2. Missing canonical registry tool fails closed with `FileNotFoundError`.
3. `Hub.control` exposes `space_layer_grant`, `space_layer_revoke`, `space_layer_publish`,
   `space_layer_sync`, `space_layer_filter`, and `gesture_bindings_resolve` delegating 100%
   to canonical registry code (verified both with lightweight delegation doubles on CI
   runners without the private registry and end-to-end against canonical registry modules).
"""

from __future__ import annotations

import asyncio
import json
import shutil
from importlib.resources import files
from pathlib import Path
from types import SimpleNamespace

import pytest

from xdive import tools_root
from xdive.server import Hub, space_layers


def _canonical_tool_available() -> bool:
    try:
        space_layers.cursor_tool_root(require_space_layer=True)
    except FileNotFoundError:
        return False
    return True


_REQUIRES_CANONICAL_TOOL = pytest.mark.skipif(
    not _canonical_tool_available(),
    reason="canonical tools/share-cursors-between-people-and-computers (with space_layer.py) unavailable",
)


async def _send_control(hub: Hub, req: dict) -> dict:
    reader = asyncio.StreamReader()
    reader.feed_data(json.dumps(req).encode("utf-8") + b"\n")
    reader.feed_eof()
    chunks = bytearray()

    class FakeWriter:
        def write(self, data: bytes) -> None:
            chunks.extend(data)

        async def drain(self) -> None:
            pass

        def close(self) -> None:
            pass

    await hub.control(reader, FakeWriter())
    return json.loads(bytes(chunks).decode("utf-8"))


# ---------------------------------------------------------------- 1. manifest & fail-closed discovery


def test_brain_tools_declares_share_cursors_from_registry():
    rows = json.loads(files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8"))["tools"]
    entry = rows["share-cursors-between-people-and-computers"]
    assert entry["from"] == "registry"
    assert "do-work/space_layer.py" in entry["files"]
    assert "do-work/gesture_tracker.py" in entry["files"]
    assert "read-data/default-gestures.json" in entry["files"]


def test_missing_canonical_space_layer_tool_fails_closed(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    empty_tools = tmp_path / "empty-tools"
    empty_tools.mkdir()
    empty_reg = tmp_path / "empty-registry"
    empty_reg.mkdir()
    monkeypatch.setattr(tools_root, "root", lambda: empty_tools)
    monkeypatch.setenv("FREEFALL_TOOL_REGISTRY", str(empty_reg))

    with pytest.raises(FileNotFoundError, match="share-cursors-between-people-and-computers"):
        space_layers.cursor_tool_root(require_space_layer=True)


# ---------------------------------------------------------------- 2. thin delegation checks (always runs on CI)


def test_control_socket_delegates_space_layer_and_gesture_ops(monkeypatch: pytest.MonkeyPatch):
    calls: list[tuple[str, object]] = []

    class _Obj:
        def __init__(self, data: dict):
            self._data = data

        def to_dict(self) -> dict:
            return dict(self._data)

    class _FakeStore:
        def configure_space(self, space_id, **kwargs):
            calls.append(("configure_space", (space_id, kwargs)))

        def grant(self, payload, *, now=None):
            calls.append(("grant", payload))
            return _Obj(payload)

        def revoke(self, space_id, actor_id, *, state="revoked", now=None):
            calls.append(("revoke", (space_id, actor_id, state)))
            return True

        def publish(self, item_data, *, requester_actor_id=None, now=None):
            calls.append(("publish", (item_data, requester_actor_id)))
            if requester_actor_id == "stranger":
                raise PermissionError("stranger refused")
            return _Obj(item_data)

        def read_space(self, space_id, **kwargs):
            calls.append(("read_space", (space_id, kwargs)))
            return [_Obj({"item_id": "c1", "space_id": space_id})]

        def read_spaces(self, space_ids, **kwargs):
            calls.append(("read_spaces", (list(space_ids), kwargs)))
            return [_Obj({"item_id": "c1", "space_id": space_ids[0]})]

    class _FakeBindings:
        def register_profile(self, profile_id, overrides):
            calls.append(("register_profile", (profile_id, overrides)))
            return {}

        def resolve(self, gesture, *, profile_id=None):
            calls.append(("resolve", (gesture, profile_id)))
            return {"gesture": gesture, "action": "mic.toggle", "source": f"profile:{profile_id}"}

        def list_bindings(self, *, profile_id=None):
            calls.append(("list_bindings", profile_id))
            return {"palm_hold": {"action": "mic.toggle"}}

    fake_mod = SimpleNamespace(
        export_space_layer_snapshot=lambda store, sid, **kw: {
            "space_id": sid,
            "identity": "1f:deadbeef",
            "payload": "{}",
        },
        merge_space_layer_snapshot=lambda store, snap, **kw: {
            "space_id": "space:demo",
            "identity": "1f:deadbeef",
            "applied": 1,
            "skipped_older": 0,
            "rejected_unauthorized": 0,
        },
        take_space_layer_snapshot=lambda src, name: {"identity": "1f:deadbeef", "payload": "{}"},
        filter_layers=lambda items, **kw: list(items),
    )

    monkeypatch.setattr(space_layers, "space_layer_module", lambda: fake_mod)

    hub = Hub(cfg=None)
    hub._space_layer_store = _FakeStore()
    hub._gesture_bindings = _FakeBindings()

    async def _run():
        g = await _send_control(
            hub,
            {
                "op": "space_layer_grant",
                "space_id": "space:demo",
                "actor_id": "alice",
                "role": "owner",
                "space_owner": "alice",
            },
        )
        assert g["value"]["grant"]["actor_id"] == "alice"

        pub = await _send_control(
            hub,
            {
                "op": "space_layer_publish",
                "item": {
                    "item_id": "c1",
                    "space_id": "space:demo",
                    "layer_id": "layer:alice",
                    "actor_id": "alice",
                    "actor_kind": "person",
                    "made_by": "alice",
                    "kind": "cursor",
                    "payload": {"x": 10, "y": 20},
                },
                "requester_actor_id": "alice",
            },
        )
        assert pub["value"]["item"]["item_id"] == "c1"

        denied = await _send_control(
            hub,
            {
                "op": "space_layer_publish",
                "item": {"item_id": "x"},
                "requester_actor_id": "stranger",
            },
        )
        assert "stranger refused" in denied["error"]

        exp = await _send_control(
            hub,
            {"op": "space_layer_sync", "mode": "export", "space_id": "space:demo", "requester_actor_id": "alice"},
        )
        assert exp["value"]["mode"] == "export"
        assert exp["value"]["snapshot"]["identity"] == "1f:deadbeef"

        mrg = await _send_control(
            hub,
            {
                "op": "space_layer_sync",
                "mode": "merge",
                "snapshot": exp["value"]["snapshot"],
                "requester_actor_id": "alice",
            },
        )
        assert mrg["value"]["applied"] == 1

        flt = await _send_control(
            hub,
            {"op": "space_layer_filter", "space_id": "space:demo", "requester_actor_id": "alice"},
        )
        assert flt["value"]["count"] == 1

        flt_multi = await _send_control(
            hub,
            {"op": "space_layer_filter", "space_ids": ["space:demo"], "requester_actor_id": "alice"},
        )
        assert flt_multi["value"]["count"] == 1

        flt_raw = await _send_control(
            hub,
            {"op": "space_layer_filter", "items": [{"item_id": "raw-1"}], "actor_ids": ["alice"]},
        )
        assert flt_raw["value"]["count"] == 1

        rev = await _send_control(
            hub,
            {"op": "space_layer_revoke", "space_id": "space:demo", "actor_id": "alice"},
        )
        assert rev["value"]["revoked"] is True

        gb = await _send_control(
            hub,
            {
                "op": "gesture_bindings_resolve",
                "profile_id": "alice",
                "overrides": {"palm_hold": "mic.toggle"},
                "gesture": "palm_hold",
            },
        )
        assert gb["value"]["binding"]["action"] == "mic.toggle"

        gb_list = await _send_control(
            hub,
            {"op": "gesture_bindings_resolve", "profile_id": "alice"},
        )
        assert "palm_hold" in gb_list["value"]["bindings"]

    asyncio.run(_run())
    called_names = [name for name, _ in calls]
    assert "configure_space" in called_names
    assert "grant" in called_names
    assert "publish" in called_names
    assert "read_space" in called_names
    assert "read_spaces" in called_names
    assert "revoke" in called_names
    assert "register_profile" in called_names
    assert "resolve" in called_names
    assert "list_bindings" in called_names


# ---------------------------------------------------------------- 3. real canonical end-to-end tests


@_REQUIRES_CANONICAL_TOOL
def test_canonical_space_layer_staged_and_registry_resolution(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    canonical_root = space_layers.cursor_tool_root(require_space_layer=True)
    sl_mod = space_layers.space_layer_module()
    gt_mod = space_layers.gesture_tracker_module()

    assert Path(sl_mod.__file__).resolve().is_relative_to(canonical_root)
    assert Path(gt_mod.__file__).resolve().is_relative_to(canonical_root)
    assert space_layers.default_gestures_path().is_file()

    # Verify staged app-bundle resolution via tools_root.root() with FREEFALL_TOOL_REGISTRY unset
    staged_tools = tmp_path / "staged-tools"
    staged_tool = staged_tools / "share-cursors-between-people-and-computers"
    (staged_tool / "do-work").mkdir(parents=True)
    (staged_tool / "read-data").mkdir(parents=True)
    for rel in (
        "do-work/space_layer.py",
        "do-work/gesture_tracker.py",
        "read-data/default-gestures.json",
    ):
        shutil.copy2(canonical_root / rel, staged_tool / rel)

    monkeypatch.delenv("FREEFALL_TOOL_REGISTRY", raising=False)
    monkeypatch.setattr(tools_root, "root", lambda: staged_tools)
    assert space_layers.cursor_tool_root(require_space_layer=True) == staged_tool.resolve()


@_REQUIRES_CANONICAL_TOOL
def test_canonical_hub_multiplayer_space_sync_acl_and_gesture_bindings():
    hub_a = Hub(cfg=None)
    hub_b = Hub(cfg=None)

    async def _run():
        # Configure shared space on both computers (owner, member, AI member, read-only viewer)
        for hub in (hub_a, hub_b):
            for actor_id, role, kind in [
                ("alice", "owner", "person"),
                ("bob", "member", "person"),
                ("ai:agent-1", "member", "ai"),
                ("viewer-42", "read-only", "person"),
            ]:
                res = await _send_control(
                    hub,
                    {
                        "op": "space_layer_grant",
                        "space_id": "space:collab-live",
                        "actor_id": actor_id,
                        "role": role,
                        "actor_kind": kind,
                    },
                )
                assert "error" not in res, res

        # Stranger rejected fail-closed
        bad = await _send_control(
            hub_a,
            {
                "op": "space_layer_filter",
                "space_id": "space:collab-live",
                "requester_actor_id": "stranger",
            },
        )
        assert "error" in bad

        # Read-only subscriber cannot publish
        ro_bad = await _send_control(
            hub_a,
            {
                "op": "space_layer_publish",
                "requester_actor_id": "viewer-42",
                "item": {
                    "item_id": "ro-attempt",
                    "space_id": "space:collab-live",
                    "layer_id": "layer:viewer-42",
                    "actor_id": "viewer-42",
                    "actor_kind": "person",
                    "made_by": "viewer-42",
                    "kind": "card",
                    "payload": {"text": "nope"},
                },
            },
        )
        assert "error" in ro_bad

        # Owner and AI publish onto Hub A; member publishes onto Hub B
        for actor_id, kind, item_id, payload in [
            ("alice", "person", "a-cursor", {"x": 300, "y": 400}),
            ("ai:agent-1", "ai", "agent-card", {"text": "Synced status ok"}),
        ]:
            pub = await _send_control(
                hub_a,
                {
                    "op": "space_layer_publish",
                    "requester_actor_id": actor_id,
                    "item": {
                        "item_id": item_id,
                        "space_id": "space:collab-live",
                        "layer_id": f"layer:{actor_id}",
                        "actor_id": actor_id,
                        "actor_kind": kind,
                        "made_by": actor_id,
                        "kind": "cursor" if kind == "person" else "card",
                        "payload": payload,
                    },
                },
            )
            assert "error" not in pub, pub

        bob_pub = await _send_control(
            hub_b,
            {
                "op": "space_layer_publish",
                "requester_actor_id": "bob",
                "item": {
                    "item_id": "b-cursor",
                    "space_id": "space:collab-live",
                    "layer_id": "layer:bob",
                    "actor_id": "bob",
                    "actor_kind": "person",
                    "made_by": "bob",
                    "kind": "cursor",
                    "payload": {"x": 700, "y": 250},
                },
            },
        )
        assert "error" not in bob_pub, bob_pub

        # Export BLAKE3 snapshot from Hub A and merge into Hub B
        exported = await _send_control(
            hub_a,
            {
                "op": "space_layer_sync",
                "mode": "export",
                "space_id": "space:collab-live",
                "requester_actor_id": "alice",
            },
        )
        snap = exported["value"]["snapshot"]
        assert snap["identity"].startswith("1f:")

        merged = await _send_control(
            hub_b,
            {
                "op": "space_layer_sync",
                "mode": "merge",
                "snapshot": snap,
                "requester_actor_id": "bob",
            },
        )
        assert merged["value"]["applied"] == 2
        assert merged["value"]["rejected_unauthorized"] == 0

        # Tampered snapshot refused fail-closed over control socket
        tampered = dict(snap)
        tampered["payload"] = snap["payload"].replace("Synced status ok", "TAMPERED")
        bad_merge = await _send_control(
            hub_b,
            {
                "op": "space_layer_sync",
                "mode": "merge",
                "snapshot": tampered,
                "requester_actor_id": "bob",
            },
        )
        assert "error" in bad_merge

        # Lens filter on Hub B sees all 3 items (alice + ai:agent-1 + bob), or isolates AI only
        all_items = await _send_control(
            hub_b,
            {
                "op": "space_layer_filter",
                "space_id": "space:collab-live",
                "requester_actor_id": "viewer-42",
            },
        )
        assert all_items["value"]["count"] == 3

        ai_only = await _send_control(
            hub_b,
            {
                "op": "space_layer_filter",
                "space_id": "space:collab-live",
                "requester_actor_id": "viewer-42",
                "actor_ids": ["ai:agent-1"],
            },
        )
        assert [it["item_id"] for it in ai_only["value"]["items"]] == ["agent-card"]

        # Instant revoke hides AI layer immediately
        rev = await _send_control(
            hub_b,
            {"op": "space_layer_revoke", "space_id": "space:collab-live", "actor_id": "ai:agent-1"},
        )
        assert rev["value"]["revoked"] is True

        after_rev = await _send_control(
            hub_b,
            {
                "op": "space_layer_filter",
                "space_id": "space:collab-live",
                "requester_actor_id": "viewer-42",
            },
        )
        assert {it["item_id"] for it in after_rev["value"]["items"]} == {"a-cursor", "b-cursor"}

        # Gesture bindings resolve defaults and per-profile overrides cleanly
        default_palm = await _send_control(
            hub_a,
            {"op": "gesture_bindings_resolve", "gesture": "palm_hold"},
        )
        assert default_palm["value"]["binding"]["action"] == "tracking.toggle_pause"

        custom_palm = await _send_control(
            hub_a,
            {
                "op": "gesture_bindings_resolve",
                "profile_id": "alice",
                "overrides": {"palm_hold": {"action": "mic.toggle", "dwell_s": 0.65}},
                "gesture": "palm_hold",
            },
        )
        assert custom_palm["value"]["binding"]["action"] == "mic.toggle"
        assert custom_palm["value"]["binding"]["source"] == "profile:alice"

    asyncio.run(_run())
