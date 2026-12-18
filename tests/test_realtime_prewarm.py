"""Unit tests for V79-11 Instant Connect standby WebSocket pre-warming."""

from __future__ import annotations

import json
import unittest
from unittest.mock import AsyncMock, MagicMock, patch

from xdive.live.openai import OpenAIRealtimeBackend
from xdive.live.qwen import QwenOmniBackend
from xdive.providers.base import ProviderError
from xdive.providers.openai_realtime import OpenAIRealtime


def _fake_cm(ws):
    cm = MagicMock()
    cm.__aenter__ = AsyncMock(return_value=ws)
    cm.__aexit__ = AsyncMock(return_value=False)
    return cm


def _ok_ws(text="OK"):
    ws = AsyncMock()
    ws.close_code = None
    ws.closed = False
    ws.recv.side_effect = [
        json.dumps({"type": "response.output_text.delta", "delta": text}),
        json.dumps({"type": "response.done", "response": {"status": "completed"}}),
    ]
    return ws


class TestOpenAIRealtimePrewarm(unittest.IsolatedAsyncioTestCase):
    async def test_prewarm_reused_by_stream_with_zero_extra_connect(self):
        now = [100.0]
        ws = _ok_ws("fast")
        cm = _fake_cm(ws)
        with patch("xdive.providers.openai_realtime.connect", return_value=cm) as mock_connect:
            provider = OpenAIRealtime(api_key="test-key", standby_ttl_s=45.0, clock=lambda: now[0])
            self.assertTrue(await provider.prewarm())
            # Second prewarm while fresh is idempotent and opens no second socket.
            self.assertTrue(await provider.prewarm())
            self.assertEqual(mock_connect.call_count, 1)

            now[0] = 110.0
            chunks = [c async for c in provider.stream([])]
            self.assertEqual(chunks, ["fast"])
            self.assertEqual(mock_connect.call_count, 1)
            self.assertTrue(provider.timing.prewarmed)
            self.assertIsNotNone(provider.timing.headers_at)
            cm.__aexit__.assert_awaited_once()

    async def test_stale_standby_falls_back_to_cold_connect(self):
        now = [10.0]
        stale_ws = _ok_ws("never")
        stale_cm = _fake_cm(stale_ws)
        fresh_ws = _ok_ws("cold")
        fresh_cm = _fake_cm(fresh_ws)
        with patch("xdive.providers.openai_realtime.connect", side_effect=[stale_cm, fresh_cm]) as mock_connect:
            provider = OpenAIRealtime(api_key="test-key", standby_ttl_s=30.0, clock=lambda: now[0])
            await provider.prewarm()
            now[0] = 50.0  # past 30s TTL
            chunks = [c async for c in provider.stream([])]
            self.assertEqual(chunks, ["cold"])
            self.assertEqual(mock_connect.call_count, 2)
            self.assertFalse(provider.timing.prewarmed)
            stale_cm.__aexit__.assert_awaited_once()
            fresh_cm.__aexit__.assert_awaited_once()

    async def test_closed_standby_falls_back_to_cold_connect(self):
        dead_ws = _ok_ws("dead")
        dead_ws.close_code = 1006
        dead_cm = _fake_cm(dead_ws)
        fresh_ws = _ok_ws("recovered")
        fresh_cm = _fake_cm(fresh_ws)
        with patch("xdive.providers.openai_realtime.connect", side_effect=[dead_cm, fresh_cm]) as mock_connect:
            provider = OpenAIRealtime(api_key="test-key")
            await provider.prewarm()
            chunks = [c async for c in provider.stream([])]
            self.assertEqual(chunks, ["recovered"])
            self.assertEqual(mock_connect.call_count, 2)
            self.assertFalse(provider.timing.prewarmed)
            dead_cm.__aexit__.assert_awaited_once()

    async def test_close_standby_cleans_up_idle_socket(self):
        ws = _ok_ws()
        cm = _fake_cm(ws)
        with patch("xdive.providers.openai_realtime.connect", return_value=cm):
            provider = OpenAIRealtime(api_key="test-key")
            await provider.prewarm()
            await provider.close_standby()
            cm.__aexit__.assert_awaited_once()
            # Second close is a safe no-op.
            await provider.close_standby()
            cm.__aexit__.assert_awaited_once()

    async def test_prewarm_best_effort_swallows_handshake_error(self):
        with patch("xdive.providers.openai_realtime.connect", side_effect=OSError("network down")):
            provider = OpenAIRealtime(api_key="test-key")
            self.assertFalse(await provider.prewarm(best_effort=True))
            with self.assertRaises(ProviderError):
                await provider.prewarm(best_effort=False)


class TestOpenAIRealtimeBackendPrewarm(unittest.IsolatedAsyncioTestCase):
    async def test_live_backend_adopts_prewarmed_socket_on_connect(self):
        now = [5.0]
        ws = AsyncMock()
        ws.close_code = None
        ws.closed = False
        cm = _fake_cm(ws)
        with patch("xdive.live.openai.connect", return_value=cm) as mock_connect:
            backend = OpenAIRealtimeBackend(api_key="test-key", standby_ttl_s=45.0, clock=lambda: now[0])
            self.assertTrue(await backend.prewarm())
            self.assertEqual(mock_connect.call_count, 1)

            now[0] = 15.0
            await backend.connect("sys prompt", [])
            self.assertEqual(mock_connect.call_count, 1)
            self.assertTrue(backend.last_connect_prewarmed)
            # session.update was sent immediately over the prewarmed socket.
            sent = json.loads(ws.send.await_args_list[0].args[0])
            self.assertEqual(sent["type"], "session.update")

            await backend.close()
            cm.__aexit__.assert_awaited_once()

    async def test_qwen_omni_inherits_prewarm(self):
        ws = AsyncMock()
        ws.close_code = None
        ws.closed = False
        cm = _fake_cm(ws)
        with patch("xdive.live.openai.connect", return_value=cm) as mock_connect:
            backend = QwenOmniBackend(api_key="qwen-key")
            self.assertTrue(await backend.prewarm())
            await backend.connect("sys", [])
            self.assertEqual(mock_connect.call_count, 1)
            self.assertTrue(backend.last_connect_prewarmed)
            await backend.close()
            cm.__aexit__.assert_awaited_once()

    async def test_live_agent_prewarm_delegates_to_backend(self):
        from xdive.live.agent import LiveAgent

        agent = object.__new__(LiveAgent)
        backend = MagicMock()
        backend.prewarm = AsyncMock(return_value=True)
        agent.backend = backend
        self.assertTrue(await agent.prewarm())
        backend.prewarm.assert_awaited_once_with(best_effort=True)

        # Backends without prewarm cleanly return False.
        agent.backend = object()
        self.assertFalse(await agent.prewarm())


if __name__ == "__main__":
    unittest.main()
