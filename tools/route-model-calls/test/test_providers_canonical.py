"""Standalone unit tests for canonical tools/route-model-calls/src/providers/."""

from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path

TOOL_ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = str(TOOL_ROOT / "src")
if SRC_DIR not in sys.path:
    sys.path.insert(0, SRC_DIR)

import providers  # noqa: E402
from providers import (  # noqa: E402
    Frame,
    Message,
    ProviderError,
    StreamTiming,
    ToolSpec,
    anthropic,
    base,
    chatgpt,
    deepseek,
    fake,
    gemini,
    gemini_computer_use,
    gemini_live,
    openai_compatible,
    openai_realtime,
    openai_responses,
    openrouter,
    vercel,
)


def test_all_submodules_import_cleanly():
    for name in providers.SUBMODULES:
        mod = providers.load_submodule(name)
        assert mod is not None


def test_canonical_tools_sorting_and_kv_cache_metrics():
    tools = [
        ToolSpec(name="zeta", description="z", parameters={"b": 2, "a": 1}),
        ToolSpec(name="alpha", description="a", parameters={"y": {"d": 4, "c": 3}, "x": 1}),
    ]
    canon = base.canonical_tools(tools)
    assert [t.name for t in canon] == ["alpha", "zeta"]
    assert list(canon[0].parameters.keys()) == ["x", "y"]
    assert list(canon[0].parameters["y"].keys()) == ["c", "d"]

    timing = StreamTiming(input_tokens=1000, cached_input_tokens=800)
    assert timing.cache_hit_ratio == 0.8


def test_fake_provider_streams_scripted_reply():
    async def _run() -> str:
        prov = fake.FakeProvider("scripted", ['click 10 20\ndone "ok"\n'])
        chunks: list[str] = []
        async for piece in prov.stream([Message(role="user", content="hi")]):
            chunks.append(piece)
        assert prov.timing.done_at is not None
        return "".join(chunks)

    out = asyncio.run(_run())
    assert 'done "ok"' in out


def test_payload_builders_across_adapters():
    msgs = [Message(role="system", content="You help."), Message(role="user", content="Click OK")]
    frame = Frame(jpeg=b"\xff\xd8\xff\xd9", width=100, height=100)
    tools = [ToolSpec(name="click", description="click", parameters={"type": "object", "properties": {"x": {"type": "integer"}}})]

    anth = anthropic.build_payload("claude-sonnet-4-5", msgs, [frame], max_tokens=200)
    assert anth["model"] == "claude-sonnet-4-5"

    oai = openai_compatible.build_payload("gpt-5", msgs, [frame], max_tokens=200)
    assert oai["model"] == "gpt-5"

    gcu = gemini_computer_use.build_payload(msgs, [frame], max_tokens=200)
    assert "contents" in gcu

    key = openai_responses.prompt_cache_key_for("gpt-5", msgs, tools)
    assert key.startswith("model-cache-")
    assert len(key) > len("model-cache-")


def test_gemini_computer_use_action_translation_and_vercel_tool_line():
    lines = gemini_computer_use.action_to_lines("click_at", {"x": 500, "y": 500}, width=1000, height=500)
    assert lines == ["click 500 250"]
    line = vercel.tool_call_line("type", '{"text": "hello world"}')
    assert line == 'type "hello world"'


def test_deepseek_and_openrouter_and_realtime_construct_cleanly():
    ds = deepseek.DeepSeekProvider("deepseek-chat", "k", "https://api.deepseek.com/v1")
    assert ds.coordinate_space == "norm1000"
    or_prov = openrouter.OpenRouterProvider("openai/gpt-5", "k", "https://openrouter.ai/api/v1")
    assert "Authorization" in or_prov.headers() or "authorization" in {k.lower() for k in or_prov.headers()}
    assert isinstance(ProviderError("secret sk-1234567890abcdef1234567890"), ProviderError)
    assert chatgpt.TOOL_NAME == "agent_commands"
    assert gemini.default_thinking("gemini-2.5-flash") is not None
    assert hasattr(gemini_live, "GeminiLiveProvider")
    assert hasattr(openai_realtime, "OpenAIRealtime")


def test_byo_providers_catalog_includes_muse_glimmer_local():
    data = json.loads((TOOL_ROOT / "read-data" / "byo-providers.json").read_text(encoding="utf-8"))
    by_id = {row["id"]: row for row in data["providers"]}
    assert "muse-glimmer-local" in by_id
    muse = by_id["muse-glimmer-local"]
    assert muse["default_base_url"] == "http://127.0.0.1:8182/v1"
    assert muse["requires_api_key"] is False
