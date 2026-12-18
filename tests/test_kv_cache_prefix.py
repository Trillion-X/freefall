"""KV-cache & prefix-stability tests (SGLang Summit 2026 / Gilford Ting levers)."""

import asyncio
import json

import httpx

from xdive.brain.prompt import build_context
from xdive.config import Config
from xdive.providers import _http, get_provider
from xdive.providers.base import Message, StreamTiming
from xdive.providers.openai_responses import prompt_cache_key_for
from xdive.types import Frame


def _sse(events):
    body = "".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n"
    return httpx.Response(200, content=body.encode(), headers={"content-type": "text/event-stream"})


def test_anthropic_prompt_cache_control_and_chr(monkeypatch):
    seen = []

    def handler(request):
        seen.append(request)
        return _sse(
            [
                {
                    "type": "message_start",
                    "message": {
                        "usage": {
                            "input_tokens": 50,
                            "cache_read_input_tokens": 1800,
                            "cache_creation_input_tokens": 0,
                        }
                    },
                },
                {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "wait 10\n"}},
                {"type": "message_delta", "usage": {"output_tokens": 3}},
                {"type": "message_stop"},
            ]
        )

    c = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    monkeypatch.setattr(_http, "client", lambda base_url="": c)
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key")
    p = get_provider("anthropic:claude-haiku-5-5", Config())
    msgs = [Message("system", "static system prompt"), Message("user", "turn 2")]

    async def go():
        return [chunk async for chunk in p.stream(msgs, max_tokens=32)]

    assert "".join(asyncio.run(go())) == "wait 10\n"
    body = json.loads(seen[0].content)
    assert body["system"] == [{"type": "text", "text": "static system prompt", "cache_control": {"type": "ephemeral"}}]
    assert p.timing.input_tokens == 1850
    assert p.timing.cached_input_tokens == 1800
    assert abs((p.timing.cache_hit_ratio or 0.0) - (1800 / 1850)) < 1e-6


def test_openai_responses_prompt_cache_key_is_stable():
    msgs_t1 = [Message("system", "same sys"), Message("user", "turn 1")]
    msgs_t2 = [Message("system", "same sys"), Message("user", "turn 2")]
    k1 = prompt_cache_key_for("gpt-6-luna", msgs_t1)
    k2 = prompt_cache_key_for("gpt-6-luna", msgs_t2)
    assert k1 is not None and k1 == k2 and k1.startswith("xdive-")
    assert prompt_cache_key_for("gpt-6-luna", [Message("user", "no sys")]) is None


def test_openai_compatible_parses_cached_tokens(monkeypatch):
    def handler(request):
        return _sse(
            [
                {"choices": [{"delta": {"content": "done\n"}}]},
                {
                    "choices": [],
                    "usage": {
                        "prompt_tokens": 2000,
                        "completion_tokens": 5,
                        "prompt_tokens_details": {"cached_tokens": 1900},
                    },
                },
            ]
        )

    c = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    monkeypatch.setattr(_http, "client", lambda base_url="": c)
    p = get_provider("openai-compatible:Qwen4-35B-A3B", Config())
    p.base_url = "http://127.0.0.1:8181/v1"

    async def go():
        return [chunk async for chunk in p.stream([Message("system", "sys"), Message("user", "go")])]

    assert "".join(asyncio.run(go())) == "done\n"
    assert p.timing.cached_input_tokens == 1900
    assert p.timing.cache_hit_ratio == 1900 / 2000


def test_build_context_keeps_static_prefix_before_volatile_tail():
    f1 = Frame(b"jpg1", 1024, 640, 1.00)
    f2 = Frame(b"jpg2", 1024, 640, 2.50)
    c1 = build_context(
        task="Open Settings",
        frame=f1,
        turn=1,
        max_turns=10,
        held="none",
        confirmed=['open "Settings"'],
        feedback=[],
        notes=["prefer dark mode"],
        hints=["Mode: background."],
        app_notes=("Settings", ["keep privacy tab"]),
        cursor_px=(100, 200),
        elements=["#1 button Save @ 500 500"],
    )
    c2 = build_context(
        task="Open Settings",
        frame=f2,
        turn=2,
        max_turns=10,
        held="shift",
        confirmed=['open "Settings"'],
        feedback=[],
        notes=["prefer dark mode"],
        hints=["Mode: background."],
        app_notes=("Settings", ["keep privacy tab"]),
        cursor_px=(420, 310),
        elements=["#1 button Close @ 900 100"],
    )
    prefix1, tail1 = c1.split("\nScreenshot:", 1)
    prefix2, tail2 = c2.split("\nScreenshot:", 1)
    assert prefix1 == prefix2
    assert tail1 != tail2
    assert "Task: Open Settings" in prefix1
    assert "Mode: background." in prefix1
    assert "Confirmed commands:" in prefix1
    assert "Turn 1 of 10" in tail1 and "Turn 2 of 10" in tail2


def test_stream_timing_cache_hit_ratio_edges():
    t = StreamTiming(input_tokens=None, cached_input_tokens=None)
    assert t.cache_hit_ratio is None
    t2 = StreamTiming(input_tokens=0, cached_input_tokens=0)
    assert t2.cache_hit_ratio is None
    t3 = StreamTiming(input_tokens=100, cached_input_tokens=95)
    assert t3.cache_hit_ratio == 0.95
