"""V80-16G regression tests:
1. Fast voice tier stays alive and receives real live cursor, app/window, active actor, and recent conversation context.
2. Blind screen/cursor denials ("I can't see your screen or your cursor") and therapist/chatbot slop are NEVER spoken.
3. Quick voice check-ins ("Okay, can you hear me?") never drop into dead silence when the router returns None.
4. Pixel-vision & UI-action queries skip blind text-only answers and route cleanly to vision route / screen brain / agent.
5. Single voice per turn: fast-handled turns never double-wake the slow chat; real work wakes the agent silently.
6. Explicit Push-to-Talk bypasses voice-gate 'short'/'other'/'unsure' drops while ambient Live mode keeps speaker protection.
"""

from __future__ import annotations

import asyncio
import json
from types import SimpleNamespace

import pytest
from test_listen import fake_speaker
from test_task_ids_across_sessions import app_session, control, hub
from ws_test_server import socket_dir

from xdive.audio import voice_gate
from xdive.config import Config
from xdive.server import answer
from xdive.server.session import HEADER, Session
from xdive.types import Frame


def _route_row(with_vision: bool = False) -> dict:
    row = {
        "answerer": {
            "model": "mlx-community/Qwen3.5-4B-MLX-8bit",
            "url": "http://127.0.0.1:1/a",
            "system": "You are {name}, a voice assistant the person is talking to out loud.",
        },
        "router": {
            "url": "http://127.0.0.1:1/r",
            "question": "answer now or real work?",
            "options": ["answer now", "real work"],
            "answers_now_when": "answer now",
        },
    }
    if with_vision:
        row["vision_answerer"] = {
            "model": "mlx-community/Qwen2.5-VL-7B",
            "url": "http://127.0.0.1:1/v",
            "system": "You are {name} with live screen vision.",
        }
    return row


def test_build_messages_injects_live_cursor_window_actors_and_recent_conversation():
    row = _route_row()
    ctx = {
        "cursor": {"x": 640, "y": 420},
        "frontmost_app": "Cursor",
        "window_title": "session.py — xdive",
        "has_screen_frame": True,
        "screen_size": [2560, 1440],
        "active_actors": ["Neon", "Clive"],
        "active_tasks": ["Fix voice gate"],
        "recent_conversation": [
            {"speaker": "person", "name": "Neon", "text": "Do you see my cursor?"},
            {"speaker": "ai", "name": "xdive", "text": "Yes, I see your cursor in Cursor."},
            {"speaker": "person", "name": "Neon", "text": "Why?"},
        ],
    }
    msgs = answer.build_messages(row, "Why?", "xdive", ctx)
    system = msgs[0]["content"]
    assert "(640, 420)" not in system
    assert "Cursor tracking: active" in system
    coord_msgs = answer.build_messages(row, "What coordinates is my cursor at?", "xdive", ctx)
    assert "(640, 420)" in coord_msgs[0]["content"]
    assert "Cursor (window: session.py — xdive)" in system
    assert "active (2560x1440)" in system
    assert "Neon, Clive" in system
    assert "Fix voice gate" in system
    assert "NEVER claim you cannot see the screen or cursor" in system
    # Trailing duplicate of current user line ("Why?") is deduplicated, prior turns stay in order.
    assert [(m["role"], m["content"]) for m in msgs[1:]] == [
        ("user", "Do you see my cursor?"),
        ("assistant", "Yes, I see your cursor in Cursor."),
        ("user", "Why?"),
    ]


def test_cursor_query_never_produces_blind_screen_denial_and_uses_live_context(monkeypatch):
    captured_contexts = []

    async def fake_route(row, text):
        return "answer now"

    async def misbehaving_sentences(row, text, name, context=None):
        captured_contexts.append(context)
        # Simulate the blind screen-denial hallucination observed in live voice logs.
        yield "I can't see your screen or your cursor."
        yield "I only hear what you say."

    monkeypatch.setattr(answer, "route", fake_route)
    monkeypatch.setattr(answer, "sentences", misbehaving_sentences)

    said, logged = [], []
    ctx = {"cursor": {"x": 712, "y": 384}, "frontmost_app": "Safari", "has_screen_frame": True}
    asyncio.run(answer.answer(_route_row(), "Do you see my cursor?", "xdive", said.append, logged.append, context=ctx))

    assert len(captured_contexts) == 1
    assert captured_contexts[0]["cursor"] == {"x": 712, "y": 384}
    assert captured_contexts[0]["frontmost_app"] == "Safari"
    assert said == ["Yes, I see your cursor in Safari."]
    assert not any("can't see your screen" in s.lower() or "only hear what you say" in s.lower() for s in said)


def test_therapist_slop_is_suppressed_and_hands_off_to_real_agent(monkeypatch, tmp_path):
    routes = tmp_path / "model-routes.json"
    routes.write_text(json.dumps({"answer-a-persons-message": _route_row()}))

    async def fake_route(row, text):
        return "answer now"

    async def slop_sentences(row, text, name, context=None):
        yield "I hear you, man."
        yield "It sounds like things are really tough right now."

    async def fake_transcribe(pcm, rate):
        return "Hey man, this is messed up."

    monkeypatch.setattr(answer, "route", fake_route)
    monkeypatch.setattr(answer, "sentences", slop_sentences)
    monkeypatch.setattr("xdive.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=fake_transcribe))
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: True)

    async def run():
        h = hub()
        h.cfg.answer_routes = str(routes)
        woke = []
        h.hearing.on_unanswered = lambda listener, heard: woke.append(heard["text"]) or True
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                said = []
                s.speaker = fake_speaker(said)
                await control(h, op="tasks", client="mcp_1")
                assert await control(h, op="listen", client="mcp_1", name="Neon", timeout_s=0.01) == {"value": None}
                await s.listen(b"\x00\x20" * 4800, source="push_to_talk")
                # Slop was blocked -> zero cringey therapist words spoken, and Neon cleanly got the turn!
                assert said == []
                assert woke == ["Hey man, this is messed up."]

    asyncio.run(run())


@pytest.mark.parametrize("utterance", ["Okay, can you hear me?", "can you hear me", "hello"])
def test_quick_voice_checkin_never_returns_dead_silence_when_router_times_out(monkeypatch, utterance):
    async def timed_out_route(row, text):
        return None  # exact 1526 ms timeout failure caught in live brain.log

    async def fast_sentences(row, text, name, context=None):
        yield "Yes, loud and clear."

    monkeypatch.setattr(answer, "route", timed_out_route)
    monkeypatch.setattr(answer, "sentences", fast_sentences)

    said, logged = [], []
    asyncio.run(answer.answer(_route_row(), utterance, "xdive", said.append, logged.append))
    assert said == ["Yes, loud and clear."]


def test_quick_voice_checkin_has_spoken_fallback_even_if_answerer_and_router_both_fail(monkeypatch):
    import httpx

    async def timed_out_route(row, text):
        return None

    async def broken_sentences(row, text, name, context=None):
        raise httpx.ConnectError("local model down")
        yield ""  # pragma: no cover

    monkeypatch.setattr(answer, "route", timed_out_route)
    monkeypatch.setattr(answer, "sentences", broken_sentences)

    said, logged = [], []
    asyncio.run(answer.answer(_route_row(), "Okay, can you hear me?", "xdive", said.append, logged.append))
    assert said == ["Yes, I hear you."]


def test_single_voice_fast_cursor_answer_does_not_double_wake_connected_agent(monkeypatch, tmp_path):
    routes = tmp_path / "model-routes.json"
    routes.write_text(json.dumps({"answer-a-persons-message": _route_row()}))

    seen_ctx = []

    async def fake_route(row, text):
        return "answer now"

    async def grounded_sentences(row, text, name, context=None):
        seen_ctx.append(context)
        yield f"Yes, I see your cursor in {context['frontmost_app']}."

    async def fake_transcribe(pcm, rate):
        return "Do you see my cursor?"

    monkeypatch.setattr(answer, "route", fake_route)
    monkeypatch.setattr(answer, "sentences", grounded_sentences)
    monkeypatch.setattr("xdive.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=fake_transcribe))
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: True)

    async def run():
        h = hub()
        h.cfg.answer_routes = str(routes)
        woke = []
        h.hearing.on_unanswered = lambda listener, heard: woke.append(heard["text"]) or True
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                s.conversation.folder = tmp_path / "conversation"
                s.state["frontmost_app"] = "Xcode"
                s.state["ax_focus"] = {"role": "AXWindow", "title": "AppState.swift"}
                s.request_pointer = {"x": 510, "y": 290}
                s.ring.push(Frame(b"\xff\xd8\xff\xd9", 1920, 1080, 1.0), seq=1)
                said = []
                s.speaker = fake_speaker(said)
                await control(h, op="tasks", client="mcp_1")
                assert await control(h, op="listen", client="mcp_1", name="Neon", timeout_s=0.01) == {"value": None}

                await s.listen(b"\x00\x20" * 4800, source="push_to_talk")
                # Fast tier answered directly with live cursor/app context -> single voice, NO slow double-wake!
                assert said == ["Yes, I see your cursor in Xcode."]
                assert woke == []
                assert seen_ctx and seen_ctx[0]["cursor"] == {"x": 510, "y": 290}
                assert seen_ctx[0]["frontmost_app"] == "Xcode"
                assert seen_ctx[0]["window_title"] == "AppState.swift"
                assert "Neon" in seen_ctx[0]["active_actors"]

    asyncio.run(run())


def test_pixel_vision_query_skips_blind_text_answerer_and_routes_to_screen_brain_with_cursor(monkeypatch, tmp_path):
    routes = tmp_path / "model-routes.json"
    routes.write_text(json.dumps({"answer-a-persons-message": _route_row(with_vision=False)}))
    sentences_called = False

    async def fail_if_called(row, text, name, context=None):
        nonlocal sentences_called
        sentences_called = True
        yield "I can't see your screen."

    async def fake_transcribe(pcm, rate):
        return "Look at this window, what's circled?"

    monkeypatch.setattr(answer, "sentences", fail_if_called)
    monkeypatch.setattr("xdive.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=fake_transcribe))
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: True)

    async def run():
        s = Session(Config(provider="fake", decider="fake", answer_routes=str(routes)), ws=None)
        s.voice_gate.start = lambda pcm: None
        s.state["frontmost_app"] = "Safari"
        s.request_pointer = {"x": 880, "y": 310}
        s.ring.push(Frame(b"\xff\xd8\xff\xd9", 1440, 900, 1.0), seq=1)
        said = []
        s.speaker = fake_speaker(said)
        planned = []

        async def fake_start(text, user=False):
            planned.append((text, user))

        s.start = fake_start

        await s.listen(b"\x00\x20" * 4800, source="push_to_talk")
        assert sentences_called is False
        assert said == []
        assert planned == [("Look at this window, what's circled?", True)]
        # Verify the vision screen brain receives live cursor coordinates in its hints.
        b = s.brain(planning=True)
        assert any('"pointer": {"x": 880, "y": 310}' in h for h in b.hints)

    asyncio.run(run())


def test_vision_answerer_route_attaches_live_jpeg_frame():
    row = _route_row(with_vision=True)
    ctx = {
        "cursor": {"x": 300, "y": 200},
        "frontmost_app": "Chrome",
        "has_screen_frame": True,
        "screen_size": [1440, 900],
        "frame_jpeg": b"\xff\xd8\xff\xe0TESTJPEG",
    }
    msgs = answer.build_messages(row, "What's circled on my screen?", "xdive", ctx, use_vision=True)
    user_content = msgs[-1]["content"]
    assert isinstance(user_content, list)
    assert user_content[0] == {"type": "text", "text": "What's circled on my screen?"}
    assert user_content[1]["type"] == "image_url"
    assert user_content[1]["image_url"]["url"].startswith("data:image/jpeg;base64,")


def test_push_to_talk_never_drops_short_or_other_voice_while_ambient_live_still_protects(monkeypatch):
    verdicts = iter(["short", "other", "short", "other"])
    heard = []
    gate_started = []

    async def fake_transcribe(pcm, rate):
        return {
            b"\x00\x20" * 400: "can you hear me",
            b"\x00\x30" * 400: "do you see my cursor",
            b"\x00\x40" * 400: "mm",
            b"\x00\x50" * 400: "someone else on TV",
        }[pcm]

    monkeypatch.setattr("xdive.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=fake_transcribe))
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: True)

    async def run():
        s = Session(Config(provider="fake", decider="fake"), ws=None)

        def fake_start(pcm):
            gate_started.append(pcm)
            return "tok"

        async def fake_judge(_tok):
            return next(verdicts)

        s.voice_gate.start = fake_start
        s.voice_gate.judge = fake_judge
        s.hearing = SimpleNamespace(
            addressee=lambda text, ao: None,
            deliver=lambda text, ao: heard.append(text) or {"to": "Neon"},
        )
        s.fan_line = lambda text, spoken=True: asyncio.sleep(0, result=False)

        # Explicit Push-to-Talk bypasses speaker verification & short-duration drops completely!
        await s.listen(b"\x00\x20" * 400, source="push_to_talk")
        await s.listen(b"\x00\x30" * 400, source="push_to_talk")
        assert heard == ["can you hear me", "do you see my cursor"]
        assert gate_started == []

        # Ambient always-on Live mode still protects against short non-stop noise and other voices!
        await s.listen(b"\x00\x40" * 400, source="live")
        await s.listen(b"\x00\x50" * 400, source="live")
        assert heard == ["can you hear me", "do you see my cursor"]
        assert len(gate_started) == 2

    asyncio.run(run())


def test_websocket_input_audio_end_uses_push_to_talk_source_and_never_drops(monkeypatch):
    """End-to-end WebSocket check: input.audio.end sets source='push_to_talk' so short utterances pass."""

    async def fake_transcribe(pcm, rate):
        return "can you hear me"

    monkeypatch.setattr("xdive.server.session.make_stt", lambda *_: SimpleNamespace(transcribe=fake_transcribe))
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: True)

    async def run():
        h = hub()
        with socket_dir() as tmp:
            async with app_session(h, tmp, "app") as (ws, s):
                # Wire a hostile voice gate that would reject everything as 'short' or 'other'.
                s.voice_gate.start = lambda pcm: "tok"

                async def hostile_judge(_tok):
                    return "other"

                s.voice_gate.judge = hostile_judge
                delivered = []
                s.hearing = SimpleNamespace(
                    addressee=lambda text, ao: None,
                    deliver=lambda text, ao: delivered.append(text) or {"to": "Neon"},
                )
                s.fan_line = lambda text, spoken=True: asyncio.sleep(0, result=False)

                await ws.send(HEADER.pack(2, 0.2, 1) + b"\x00\x20" * 400)
                await ws.send(json.dumps({"type": "input.audio.end", "data": {"pointer": {"x": 120, "y": 240}}}))
                for _ in range(100):
                    if delivered:
                        break
                    await asyncio.sleep(0.01)
                assert delivered == ["can you hear me"]
                assert s.request_pointer == {"x": 120.0, "y": 240.0}

    asyncio.run(run())


def test_push_to_talk_still_drops_genuinely_empty_silent_audio(monkeypatch):
    monkeypatch.setattr("xdive.server.session.heard_speech", lambda *_: False)

    async def run():
        s = Session(Config(provider="fake", decider="fake"), ws=None)
        delivered = []
        s.hearing = SimpleNamespace(
            addressee=lambda text, ao: None,
            deliver=lambda text, ao: delivered.append(text) or {"to": "Neon"},
        )
        await s.listen(b"\x00\x00" * 400, source="push_to_talk")
        assert delivered == []

    asyncio.run(run())


def test_voice_gate_lets_through_unit_contract():
    # Push-to-talk always lets through regardless of short/other/unsure verdicts.
    assert voice_gate.lets_through("short", False, source="push_to_talk") is True
    assert voice_gate.lets_through("other", False, source="push_to_talk") is True
    assert voice_gate.lets_through("unsure", False, source="push_to_talk") is True
    # Ambient Live mode preserves speaker protection.
    assert voice_gate.lets_through("short", False, source="live") is False
    assert voice_gate.lets_through("short", True, source="live") is True
    assert voice_gate.lets_through("other", True, source="live") is False
    assert voice_gate.lets_through("me", False, source="live") is True


def test_unasked_cursor_coords_stripped_from_history_and_blocked_from_speaking(monkeypatch):
    """V80-16O regression: 10 poisoned history rows of '(1119, 26) in T3 Code' must NEVER reach the LLM
    or be spoken back on 'hello' or speaker echo, while explicit coordinate questions still work."""
    assert answer.is_unasked_cursor_coords("The cursor is at (1119, 26) in T3 Code.", "hello") is True
    assert answer.is_unasked_cursor_coords("The cursor is now at (1119, 26) in T3 Code.", "twenty six.") is True
    assert answer.is_unasked_cursor_coords("Your pointer is still at (400, 300).", "In T three.") is True
    assert (
        answer.is_unasked_cursor_coords("The cursor is at (1119, 26) in T3 Code.", "What coordinates is my cursor at?")
        is False
    )
    assert (
        answer.is_unasked_cursor_coords("Your mouse position is (1119, 26).", "What pixel position is my mouse?")
        is False
    )
    assert answer.is_unasked_cursor_coords("Yes, I see your cursor in T3 Code.", "Do you see my cursor?") is False

    poisoned_history = []
    for i in range(10):
        poisoned_history.append({"speaker": "person", "name": "User", "text": f"turn {i}"})
        poisoned_history.append({"speaker": "ai", "name": "xdive", "text": "The cursor is at (1119, 26) in T3 Code."})
    poisoned_history.append({"speaker": "person", "name": "User", "text": "hello"})

    ctx = {
        "cursor": {"x": 1119, "y": 26},
        "frontmost_app": "T3 Code",
        "has_screen_frame": True,
        "recent_conversation": poisoned_history,
    }

    # 1. Poisoned assistant cursor-coordinate turns are completely stripped from LLM messages.
    msgs = answer.build_messages(_route_row(), "hello", "xdive", ctx)
    assistant_msgs = [m["content"] for m in msgs if m["role"] == "assistant"]
    assert assistant_msgs == []
    assert not any("1119" in str(m["content"]) for m in msgs)

    # 2. Even if the LLM still tries to repeat the cursor coordinates on "hello", answer() blocks it!
    async def fake_route(row, text):
        return "answer now"

    async def poisoned_llm(row, text, name, context=None):
        yield "The cursor is at (1119, 26) in T3 Code."

    monkeypatch.setattr(answer, "route", fake_route)
    monkeypatch.setattr(answer, "sentences", poisoned_llm)

    said_hello, logged_hello = [], []
    asyncio.run(answer.answer(_route_row(), "hello", "xdive", said_hello.append, logged_hello.append, context=ctx))
    assert not any("1119" in s or "cursor is at" in s.lower() for s in said_hello)
    assert said_hello == ["Yes, I'm here."]

    # 3. On speaker echo ("twenty six."), unasked cursor coordinates are silently dropped (breaks feedback loop).
    said_echo, logged_echo = [], []
    asyncio.run(answer.answer(_route_row(), "twenty six.", "xdive", said_echo.append, logged_echo.append, context=ctx))
    assert said_echo == []

    # 4. Explicit coordinate request still allows the numeric coordinate reply.
    said_explicit, logged_explicit = [], []
    asyncio.run(
        answer.answer(
            _route_row(),
            "What exact coordinates is my cursor at?",
            "xdive",
            said_explicit.append,
            logged_explicit.append,
            context=ctx,
        )
    )
    assert said_explicit == ["The cursor is at (1119, 26) in T3 Code."]
