"""KV-cache & prefix-stability tests (SGLang Summit 2026 / Gilford Ting levers)."""

import asyncio
import json

import httpx

from xdive.act.executor import Executor
from xdive.act.quartz import DryRunBackend
from xdive.brain import Brain, BrainConfig
from xdive.brain.prompt import build_context
from xdive.clock import SessionClock
from xdive.config import Config
from xdive.decide.base import Question
from xdive.decide.fake import FakeDecider
from xdive.decide.structured import StructuredDecider
from xdive.elements import ElementStore, parse_table
from xdive.live.interactions import create_event as interactions_create_event
from xdive.live.openai import OpenAIRealtimeBackend
from xdive.live.resolve import ProviderGrounder
from xdive.providers import _http, get_provider
from xdive.providers.anthropic import build_payload as anthropic_payload
from xdive.providers.base import Message, StreamTiming, canonical_tools
from xdive.providers.fake import FakeProvider
from xdive.providers.gemini_computer_use import build_payload as gemini_cu_payload
from xdive.providers.openai_compatible import build_payload as openai_compat_payload
from xdive.providers.openai_responses import prompt_cache_key_for
from xdive.safety.gate import SafetyGate
from xdive.safety import KillSwitch
from xdive.screen import FrameRing
from xdive.types import Frame, ToolSpec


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


def test_build_context_active_window_change_preserves_static_prefix():
    """Switching active window (app_notes) + timestamp + cursor must not invalidate static prefix."""
    f1 = Frame(b"jpg1", 1280, 800, 10.12)
    f2 = Frame(b"jpg2", 1280, 800, 24.87)
    common = dict(
        task="Reply to Alice and update settings",
        max_turns=8,
        confirmed=['open "Mail"'],
        feedback=[],
        notes=["use concise tone"],
        hints=["Mode: background.", "User memory: likes dark theme"],
    )
    c1 = build_context(
        frame=f1,
        turn=1,
        held="none",
        cursor_px=(120, 240),
        app_notes=("Mail", ["Sign with Best, Sam"]),
        elements=['#1 button "Reply" @300,200'],
        **common,
    )
    c2 = build_context(
        frame=f2,
        turn=2,
        held="cmd",
        cursor_px=(880, 610),
        app_notes=("Settings", ["Keep privacy tab open"]),
        elements=['#1 button "Privacy" @400,100'],
        **common,
    )
    prefix1, tail1 = c1.split("\nScreenshot:", 1)
    prefix2, tail2 = c2.split("\nScreenshot:", 1)
    assert prefix1 == prefix2
    assert "User memory: likes dark theme" in prefix1
    assert "Sign with Best, Sam" in tail1 and "Sign with Best, Sam" not in prefix1
    assert "Keep privacy tab open" in tail2 and "Keep privacy tab open" not in prefix2
    assert "captured at t=10.12s" in tail1 and "captured at t=24.87s" in tail2


def test_consecutive_brain_turns_keep_identical_system_prompt_when_elements_arrive_turn_2(monkeypatch):
    """When ElementStore is enabled on the session, Turn 1 (no table yet) and Turn 2 (table arrived)
    must emit byte-identical system prompts so Turn 1 KV cache is never busted."""
    import brain_host

    brain_host.as_brain_host(monkeypatch, "macos")
    clock = SessionClock()
    ring = FrameRing()
    f1 = ring.push(Frame(b"\xff\xd8f1", 1280, 800, 1.0))
    store = ElementStore()
    provider = FakeProvider(script=["click 10 10\n", 'done "ok"\n'])
    ks = KillSwitch()
    decider = FakeDecider({"risk": 0, "step_done": 0.9})
    brain = Brain(
        provider=provider,
        decider=decider,
        ring=ring,
        executor=Executor(DryRunBackend(), clock, ks),
        gate=SafetyGate(decider, platform="macos"),
        clock=clock,
        killswitch=ks,
        elements=store,
        config=BrainConfig(max_turns=3, dry_run=True),
        printer=lambda _: None,
    )

    orig_stream = provider.stream

    async def stream_with_late_table(messages, *, images=(), tools=(), max_tokens=800):
        async for chunk in orig_stream(messages, images=images, tools=tools, max_tokens=max_tokens):
            yield chunk
        # After turn 1 completes, push a newer frame + accessibility table for turn 2.
        if len(provider.calls) == 1:
            f2 = ring.push(Frame(b"\xff\xd8f2", 1280, 800, 2.5))
            store.put(
                parse_table(
                    {
                        "table": "t2",
                        "frame_seq": f2.seq,
                        "frame": [1280, 800],
                        "elements": [{"n": 1, "role": "AXButton", "title": "Save", "x": 10, "y": 10, "w": 60, "h": 24}],
                    }
                )
            )

    provider.stream = stream_with_late_table
    assert f1.seq == 1
    result = asyncio.run(brain.run("Save the file"))
    assert result.status == "done" and len(provider.calls) == 2
    sys_t1 = provider.calls[0]["messages"][0].content
    sys_t2 = provider.calls[1]["messages"][0].content
    assert sys_t1 == sys_t2
    assert "press #N" in sys_t1


def test_tool_schema_prefix_is_byte_identical_across_turns_and_providers():
    """Scrambled tool order + scrambled JSON schema keys must serialize identically everywhere."""
    t_click_a = ToolSpec(
        "click",
        "Click at coordinates",
        {"required": ["x", "y"], "properties": {"y": {"type": "integer"}, "x": {"type": "integer"}}, "type": "object"},
    )
    t_type_a = ToolSpec(
        "type",
        "Type text",
        {"properties": {"text": {"type": "string"}}, "type": "object", "required": ["text"]},
    )
    t_click_b = ToolSpec(
        "click",
        "Click at coordinates",
        {"type": "object", "properties": {"x": {"type": "integer"}, "y": {"type": "integer"}}, "required": ["x", "y"]},
    )
    t_type_b = ToolSpec(
        "type",
        "Type text",
        {"required": ["text"], "type": "object", "properties": {"text": {"type": "string"}}},
    )
    tools_t1 = [t_type_a, t_click_a]
    tools_t2 = [t_click_b, t_type_b]
    msgs_t1 = [Message("system", "Static system instructions."), Message("user", "Turn 1\nScreenshot: t=1.00s")]
    msgs_t2 = [Message("system", "Static system instructions."), Message("user", "Turn 2\nScreenshot: t=5.42s")]

    assert [t.name for t in canonical_tools(tools_t1)] == ["click", "type"]

    # Local MLX / SGLang / OpenAI-compatible (Qwen4-35B-A3B, Muse-Glimmer-1.5)
    p1 = openai_compat_payload("Qwen4-35B-A3B", msgs_t1, (), 400, tools=tools_t1)
    p2 = openai_compat_payload("Qwen4-35B-A3B", msgs_t2, (), 400, tools=tools_t2)
    assert p1["messages"][0] == p2["messages"][0]
    assert json.dumps(p1["tools"]) == json.dumps(p2["tools"])

    # Anthropic (tools -> system -> messages cache breakpoints)
    a1 = anthropic_payload("claude-haiku-5-5", msgs_t1, (), 400, tools=tools_t1)
    a2 = anthropic_payload("claude-haiku-5-5", msgs_t2, (), 400, tools=tools_t2)
    assert a1["system"] == a2["system"]
    assert json.dumps(a1["tools"]) == json.dumps(a2["tools"])
    assert a1["tools"][-1]["cache_control"] == {"type": "ephemeral"}

    # OpenAI Responses prompt_cache_key includes canonical tools and ignores input order
    k1 = prompt_cache_key_for("gpt-6-luna", msgs_t1, tools=tools_t1)
    k2 = prompt_cache_key_for("gpt-6-luna", msgs_t2, tools=tools_t2)
    assert k1 is not None and k1 == k2

    # Gemini Computer Use sorts tools + excludedPredefinedFunctions
    g1 = gemini_cu_payload(msgs_t1, (), tools=tools_t1, excluded_predefined_functions=["wait", "drag_and_drop"])
    g2 = gemini_cu_payload(msgs_t2, (), tools=tools_t2, excluded_predefined_functions=["drag_and_drop", "wait"])
    assert g1["systemInstruction"] == g2["systemInstruction"]
    assert json.dumps(g1["tools"]) == json.dumps(g2["tools"])

    # Live backends (OpenAI Realtime + Gemini Interactions)
    rt = OpenAIRealtimeBackend(api_key="test-key")
    s1 = rt.session_update("Static live prompt", tools_t1)
    s2 = rt.session_update("Static live prompt", tools_t2)
    assert json.dumps(s1["session"]["tools"]) == json.dumps(s2["session"]["tools"])

    i1 = interactions_create_event("gemini-live-duplex-1", "Static live prompt", tools_t1, thinking="low", voice=None)
    i2 = interactions_create_event("gemini-live-duplex-1", "Static live prompt", tools_t2, thinking="low", voice=None)
    assert json.dumps(i1["tools"]) == json.dumps(i2["tools"])


def test_gemini_and_vercel_parse_cached_tokens(monkeypatch):
    def gemini_handler(request):
        return _sse(
            [
                {"candidates": [{"content": {"parts": [{"text": "wait 1\n"}]}}]},
                {
                    "usageMetadata": {
                        "promptTokenCount": 1600,
                        "candidatesTokenCount": 4,
                        "cachedContentTokenCount": 1200,
                    }
                },
            ]
        )

    c = httpx.AsyncClient(transport=httpx.MockTransport(gemini_handler))
    monkeypatch.setattr(_http, "client", lambda base_url="": c)
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    gp = get_provider("gemini:gemini-3.1-flash-lite", Config())

    async def run_g():
        return [chunk async for chunk in gp.stream([Message("system", "sys"), Message("user", "go")])]

    assert "".join(asyncio.run(run_g())) == "wait 1\n"
    assert gp.timing.cached_input_tokens == 1200
    assert gp.timing.cache_hit_ratio == 1200 / 1600

    def vercel_handler(request):
        return _sse(
            [
                {"choices": [{"delta": {"content": "wait 1\n"}}]},
                {
                    "choices": [],
                    "usage": {
                        "prompt_tokens": 1000,
                        "completion_tokens": 3,
                        "prompt_tokens_details": {"cached_tokens": 800},
                    },
                },
            ]
        )

    c2 = httpx.AsyncClient(transport=httpx.MockTransport(vercel_handler))
    monkeypatch.setattr(_http, "client", lambda base_url="": c2)
    monkeypatch.setenv("AI_GATEWAY_API_KEY", "test-key")
    vp = get_provider("vercel:openai/gpt-6-luna", Config())

    async def run_v():
        return [chunk async for chunk in vp.stream([Message("system", "sys"), Message("user", "go")])]

    assert "".join(asyncio.run(run_v())) == "wait 1\n"
    assert vp.timing.cached_input_tokens == 800
    assert vp.timing.cache_hit_ratio == 0.8


def test_structured_decider_and_grounder_place_static_prefix_before_volatile_tail():
    fake = FakeProvider(
        script=[
            '{"answers":[{"name":"risk","type":"predicate","probability":0.1}]}',
            '{"answers":[{"name":"risk","type":"predicate","probability":0.9}]}',
        ]
    )
    decider = StructuredDecider(fake)
    q = Question(name="risk", kind="predicate", instructions="Is this action dangerous?")
    asyncio.run(decider.decide([q], text="click 10 10", state={"b": 2, "a": 1}))
    asyncio.run(decider.decide([q], text="click 99 99", state={"a": 1, "b": 2}))
    u1 = fake.calls[0]["messages"][1].content
    u2 = fake.calls[1]["messages"][1].content
    assert fake.calls[0]["messages"][0].content == fake.calls[1]["messages"][0].content
    # Static questions + canonical state prefix stays identical before volatile text.
    assert u1.split(', "text":', 1)[0] == u2.split(', "text":', 1)[0]

    g_fake = FakeProvider(script=["click 100 200\n", "click 300 400\n"])
    grounder = ProviderGrounder.__new__(ProviderGrounder)
    grounder.provider = g_fake
    grounder.name = "fake"
    grounder.calls = 0
    grounder.input_tokens = 0
    grounder.output_tokens = 0
    f = Frame(b"jpg", 1280, 800, 1.0)
    asyncio.run(grounder.locate("Save button", f))
    asyncio.run(grounder.locate("Cancel button", f))
    gm1 = g_fake.calls[0]["messages"]
    gm2 = g_fake.calls[1]["messages"]
    assert gm1[0].content == gm2[0].content
    assert gm1[1].content.split("\nClick the center of:", 1)[0] == gm2[1].content.split("\nClick the center of:", 1)[0]
