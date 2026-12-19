"""Tests for V80-7 thin glue in xdive:
1. `brain_tools.json` declares `route-model-calls` as `"from": "registry"` with
   `do-work/harnesses-and-byo.mjs`, `read-data/agent-harnesses.json`, and
   `read-data/byo-providers.json`.
2. Control socket ops `harnesses_list`, `byo_models_list`, `byo_models_save`,
   and `byo_models_remove` delegate cleanly to canonical `tools/route-model-calls`.
"""

from __future__ import annotations

import asyncio
import json
import os
from importlib.resources import files
from pathlib import Path

import pytest

from xdive.server import Hub, harnesses_and_byo


async def _send_control(hub: Hub, req: dict) -> dict:
    reader = asyncio.StreamReader()
    reader.feed_data(json.dumps(req).encode() + b"\n")
    reader.feed_eof()
    chunks = bytearray()

    class FakeWriter:
        def write(self, data):
            chunks.extend(data)

        async def drain(self):
            pass

        def close(self):
            pass

    await hub.control(reader, FakeWriter())
    return json.loads(bytes(chunks).decode())


def _has_canonical_tool() -> bool:
    try:
        harnesses_and_byo.harnesses_and_byo_script_path()
        return True
    except FileNotFoundError:
        return False


def _registry_root() -> Path:
    return Path(os.environ.get("FREEFALL_TOOL_REGISTRY") or (Path.home() / "dev" / "tool-registry"))


def test_brain_tools_declares_route_model_calls_v80_7_files():
    raw_text = files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8")
    data = json.loads(raw_text)
    assert set(data.keys()) == {"_what", "tools"}
    row = data["tools"]["route-model-calls"]
    for expected in (
        "src/model-routes.json",
        "src/providers/*.py",
        "do-work/harnesses-and-byo.mjs",
        "read-data/agent-harnesses.json",
        "read-data/byo-providers.json",
    ):
        assert expected in row["files"]
    assert "capture-and-play-live-audio" in data["tools"]


def test_brain_tools_patterns_resolve_canonical_route_model_calls_files():
    from xdive import tools_root

    row = json.loads(files("xdive").joinpath("brain_tools.json").read_text(encoding="utf-8"))["tools"][
        "route-model-calls"
    ]
    if row.get("from") == "registry":
        if not _has_canonical_tool():
            pytest.skip("canonical tool-registry checkout with V80-7 route-model-calls is unavailable")
        src = _registry_root() / "tools" / "route-model-calls"
    else:
        src = tools_root.root() / "route-model-calls"
    for pattern in row["files"]:
        assert [p for p in src.glob(pattern) if p.is_file()], f"route-model-calls: {pattern}"
    templates = harnesses_and_byo.list_byo_provider_templates()
    assert any(t.get("id") == "muse-glimmer-local" for t in templates)


def test_harnesses_list_control_op_probes_non_invasively(tmp_path):
    if not _has_canonical_tool():
        pytest.skip("canonical tool-registry checkout with V80-7 route-model-calls is unavailable")
    asyncio.run(_run_harnesses_list_test(tmp_path))


async def _run_harnesses_list_test(tmp_path: Path):
    bin_dir = tmp_path / "bin"
    apps_dir = tmp_path / "Applications"
    bin_dir.mkdir()
    apps_dir.mkdir()

    marker = tmp_path / "executed"
    for name in ("opencode", "pi", "hermes"):
        exe = bin_dir / name
        exe.write_text(f'#!/bin/sh\necho ran > "{marker}"\n', encoding="utf-8")
        exe.chmod(0o755)
    (apps_dir / "Cursor.app").mkdir()

    hub = Hub(cfg=None)
    res = await _send_control(
        hub,
        {
            "op": "harnesses_list",
            "path_env": str(bin_dir),
            "apps_dir": str(apps_dir),
            "env": {"CUSTOM_ACP_SOCKET": "/tmp/acp.sock"},
            "extra_harnesses": [
                {
                    "id": "custom-local-harness",
                    "name": "Custom Local",
                    "category": "cli",
                    "binaries": ["pi"],
                    "protocols": ["acp"],
                    "connect_hint": "Local custom harness",
                }
            ],
        },
    )
    assert "error" not in res, res
    val = res["value"]
    assert val["ok"] is True
    assert val["total_count"] >= 18
    by_id = {h["id"]: h for h in val["harnesses"]}
    assert by_id["opencode"]["installed"] is True
    assert by_id["pi"]["installed"] is True
    assert by_id["hermes"]["installed"] is True
    assert by_id["cursor"]["installed"] is True
    assert by_id["custom-acp"]["installed"] is True
    assert by_id["custom-acp"]["connect_mode"] == "unix-socket"
    assert by_id["custom-local-harness"]["installed"] is True
    assert by_id["aider"]["installed"] is False
    assert not marker.exists(), "probing must never execute harness binaries"


def test_byo_models_control_ops_crud_validation_and_persistence(tmp_path):
    if not _has_canonical_tool():
        pytest.skip("canonical tool-registry checkout with V80-7 route-model-calls is unavailable")
    asyncio.run(_run_byo_models_test(tmp_path))


async def _run_byo_models_test(tmp_path: Path):
    byo_file = tmp_path / "byo-models.json"
    hub = Hub(cfg=None, byo_models_path=byo_file)

    # 1. List templates + empty saved models
    listed = await _send_control(hub, {"op": "byo_models_list"})
    assert "error" not in listed, listed
    assert listed["value"]["models"] == []
    provider_ids = {p["id"] for p in listed["value"]["providers"]}
    assert {"ollama", "lm-studio", "mlx-local", "openrouter", "groq", "deepseek", "custom-openai-compatible"}.issubset(
        provider_ids
    )

    # 2. Fail-closed rejections: remote http:// and raw api_key inline
    bad_http = await _send_control(
        hub,
        {
            "op": "byo_models_save",
            "entry": {
                "display_name": "Insecure Remote",
                "provider_id": "custom-openai-compatible",
                "base_url": "http://api.example.com/v1",
                "model_id": "bad-model",
            },
        },
    )
    assert "error" in bad_http

    bad_secret = await _send_control(
        hub,
        {
            "op": "byo_models_save",
            "entry": {
                "display_name": "Leaked Key",
                "provider_id": "openrouter",
                "base_url": "https://openrouter.ai/api/v1",
                "model_id": "openai/gpt-5",
                "api_key": "sk-never-allowed",
            },
        },
    )
    assert "error" in bad_secret

    # 3. Save local Ollama + cloud OpenRouter (opaque Keychain ref only)
    saved_local = await _send_control(
        hub,
        {
            "op": "byo_models_save",
            "entry": {
                "id": "local-qwen3",
                "display_name": "Local Qwen3",
                "provider_id": "ollama",
                "base_url": "http://127.0.0.1:11434/v1",
                "model_id": "qwen3:8b",
            },
        },
    )
    assert "error" not in saved_local, saved_local
    assert saved_local["value"]["created"] is True
    assert len(saved_local["value"]["models"]) == 1

    saved_cloud = await _send_control(
        hub,
        {
            "op": "byo_models_save",
            "entry": {
                "id": "openrouter-sonnet",
                "display_name": "OpenRouter Sonnet",
                "provider_id": "openrouter",
                "base_url": "https://openrouter.ai/api/v1",
                "model_id": "anthropic/claude-sonnet-4.5",
                "api_key_ref": "BYO_API_KEY_OPENROUTER_SONNET",
            },
        },
    )
    assert "error" not in saved_cloud, saved_cloud
    assert len(saved_cloud["value"]["models"]) == 2

    # 4. Persistence across Hub restart
    hub2 = Hub(cfg=None, byo_models_path=byo_file)
    restored = await _send_control(hub2, {"op": "byo_models_list"})
    assert "error" not in restored, restored
    assert [m["id"] for m in restored["value"]["models"]] == ["local-qwen3", "openrouter-sonnet"]

    # 5. Remove entry & verify persistence
    removed = await _send_control(hub2, {"op": "byo_models_remove", "id": "local-qwen3"})
    assert "error" not in removed, removed
    assert removed["value"]["removed"] is True
    assert [m["id"] for m in removed["value"]["models"]] == ["openrouter-sonnet"]

    hub3 = Hub(cfg=None, byo_models_path=byo_file)
    after = await _send_control(hub3, {"op": "byo_models_list"})
    assert [m["id"] for m in after["value"]["models"]] == ["openrouter-sonnet"]
