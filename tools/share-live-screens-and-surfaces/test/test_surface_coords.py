"""Python unit + live Unix socket + cross-process E2E tests for share-live-screens-and-surfaces."""

from __future__ import annotations

import json
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

TOOL_ROOT = Path(__file__).resolve().parent.parent
DO_WORK = TOOL_ROOT / "do-work"
if str(DO_WORK) not in sys.path:
    sys.path.insert(0, str(DO_WORK))

import capture_bridge  # noqa: E402
import surface_coords  # noqa: E402


class TestSurfaceCoords(unittest.TestCase):
    def test_aspect_ratio_and_letterbox_round_trips_under_half_pixel(self) -> None:
        cases = [
            (
                "16:9 Studio Display Retina 2x on 4:3 iPad",
                {"width": 1024, "height": 768},
                {"origin_x": 0, "origin_y": 0, "width_pt": 2560, "height_pt": 1440, "backing_scale": 2, "stream_w": 5120, "stream_h": 2880},
            ),
            (
                "16:9 Host on portrait iPhone",
                {"width": 390, "height": 844},
                {"origin_x": 0, "origin_y": 0, "width_pt": 1920, "height_pt": 1080, "backing_scale": 2, "stream_w": 3840, "stream_h": 2160},
            ),
            (
                "16:9 Host on 21:9 Ultrawide",
                {"width": 3440, "height": 1440},
                {"origin_x": 0, "origin_y": 0, "width_pt": 1920, "height_pt": 1080, "backing_scale": 1, "stream_w": 1920, "stream_h": 1080},
            ),
            (
                "Secondary display negative origin",
                {"width": 1512, "height": 982},
                {"origin_x": -2560, "origin_y": 120, "width_pt": 2560, "height_pt": 1440, "backing_scale": 2, "stream_w": 2560, "stream_h": 1440},
            ),
            (
                "Cropped YouTube window bounds",
                {"width": 1440, "height": 900},
                {"origin_x": 320, "origin_y": 140, "width_pt": 1280, "height_pt": 720, "backing_scale": 2, "stream_w": 2560, "stream_h": 1440},
            ),
        ]
        samples = [(0.0, 0.0), (0.5, 0.4), (0.25, 0.75), (0.883, 0.147), (1.0, 1.0)]

        for name, viewer, surface in cases:
            for u, v in samples:
                host = surface_coords.normalized_to_host(u, v, surface)
                vpos = surface_coords.host_to_viewer(host["screen_x"], host["screen_y"], viewer, surface)
                self.assertTrue(vpos["inside_surface"], name)
                back = surface_coords.viewer_to_host(vpos["vx"], vpos["vy"], viewer, surface)
                self.assertTrue(back["inside_video"], name)
                self.assertLess(abs(back["screen_x"] - host["screen_x"]), 0.5, name)
                self.assertLess(abs(back["screen_y"] - host["screen_y"]), 0.5, name)
                self.assertLess(abs(back["pixel_x"] - host["pixel_x"]), 0.5, name)
                self.assertLess(abs(back["pixel_y"] - host["pixel_y"]), 0.5, name)

    def test_letterbox_detection(self) -> None:
        top = surface_coords.viewer_to_normalized(195, 10, 390, 844, 1920, 1080)
        self.assertFalse(top["inside_video"])
        clamped = surface_coords.viewer_to_normalized(195, 10, 390, 844, 1920, 1080, clamp=True)
        self.assertFalse(clamped["inside_video"])
        self.assertEqual(clamped["v"], 0.0)

    def test_js_python_numeric_parity(self) -> None:
        # Compare Python and Node outputs across challenging geometries (<1e-6 diff)
        bounds = {"origin_x": -2560, "origin_y": 120, "width_pt": 2560, "height_pt": 1440, "backing_scale": 2, "stream_w": 5120, "stream_h": 2880}
        viewer = {"width": 390, "height": 844}
        js_script = (
            f"import {{ viewerToHost }} from '{(DO_WORK / 'surface_coords.mjs').as_uri()}';"
            f"const out = viewerToHost(214.5, 412.25, {json.dumps(viewer)}, {json.dumps(bounds)});"
            "console.log(JSON.stringify(out));"
        )
        res = subprocess.run(["node", "--input-type=module", "-e", js_script], check=True, capture_output=True, text=True)
        js_out = json.loads(res.stdout)
        py_out = surface_coords.viewer_to_host(214.5, 412.25, viewer, bounds)
        self.assertEqual(js_out["insideVideo"], py_out["inside_video"])
        self.assertAlmostEqual(js_out["u"], py_out["u"], places=9)
        self.assertAlmostEqual(js_out["v"], py_out["v"], places=9)
        self.assertAlmostEqual(js_out["screenX"], py_out["screen_x"], places=6)
        self.assertAlmostEqual(js_out["screenY"], py_out["screen_y"], places=6)
        self.assertAlmostEqual(js_out["streamX"], py_out["stream_x"], places=6)
        self.assertAlmostEqual(js_out["streamY"], py_out["stream_y"], places=6)


class TestCaptureBridgeAndOverlaySocket(unittest.TestCase):
    def setUp(self) -> None:
        self.translator = capture_bridge.OverlayEventTranslator(room_id="room-remote-pair")
        self.translator.register_surface(
            {
                "surface_id": "surf-video",
                "owner_actor": "host-user",
                "computer_id": "host-studio",
                "kind": "window",
                "title": "Video Window",
                "acl_mode": "draw",
                "bounds": {
                    "origin_x": 320,
                    "origin_y": 140,
                    "width_pt": 1280,
                    "height_pt": 720,
                    "backing_scale": 2,
                    "stream_w": 2560,
                    "stream_h": 1440,
                },
            }
        )

    def test_fail_closed_acl_view_draw_control(self) -> None:
        ev_circle = {"surface_id": "surf-video", "actor_id": "guest-peer", "kind": "circle", "u": 0.5, "v": 0.4, "radius_norm": 0.05}
        with self.assertRaises(capture_bridge.BridgeAccessError):
            self.translator.translate(ev_circle, peer_acl_mode="view")

        ok = self.translator.translate(ev_circle, peer_acl_mode="draw")
        self.assertEqual(ok["draw_lines"], ["circle 1280 576 72 color=#00E5FF @guest-peer-circle"])
        self.assertEqual(ok["mapped"]["screen_x"], 960.0)
        self.assertEqual(ok["mapped"]["screen_y"], 428.0)

        # Control refused on draw-only surface and without explicit approval
        self.translator.register_surface(
            {
                "surface_id": "surf-control",
                "owner_actor": "host-user",
                "computer_id": "host-studio",
                "kind": "display",
                "title": "Control Display",
                "acl_mode": "control",
                "width": 1920,
                "height": 1080,
            }
        )
        ev_click = {"surface_id": "surf-control", "actor_id": "guest-peer", "kind": "control_click", "u": 0.5, "v": 0.5}
        with self.assertRaises(capture_bridge.BridgeAccessError):
            self.translator.translate(ev_click, peer_acl_mode="control", control_approval=None)

        now_ms = time.time() * 1000.0
        approved = self.translator.translate(
            ev_click,
            peer_acl_mode="control",
            control_approval={"actor_id": "guest-peer", "approved_by": "host-user", "expires_at": now_ms + 60_000, "revoked": False},
            now_ms=now_ms,
        )
        self.assertEqual(approved["operation"], "control")
        self.assertEqual(approved["mapped"]["screen_x"], 960.0)

    def test_hidden_actor_layer_skips_desktop_draw_but_preserves_space_layer(self) -> None:
        self.translator.set_layer_visible("surf-video", "guest-peer", False)
        out = self.translator.translate(
            {"surface_id": "surf-video", "actor_id": "guest-peer", "kind": "circle", "u": 0.5, "v": 0.4},
            peer_acl_mode="draw",
        )
        ops = [p["op"] for p in out["socket_payloads"]]
        self.assertNotIn("act", ops)
        self.assertIn("space_layer_publish", ops)

    def test_translate_stroke_arrow_box_label_cursor_and_erase(self) -> None:
        stroke = self.translator.translate(
            {
                "surface_id": "surf-video",
                "actor_id": "guest-peer",
                "kind": "stroke",
                "points": [[0.1, 0.2], [0.5, 0.5], [0.9, 0.8]],
                "color": "#ff4d94",
                "width": 6,
                "item_id": "s1",
            },
            peer_acl_mode="draw",
        )
        self.assertEqual(
            stroke["draw_lines"][0].split(),
            ["stroke", "256", "288", "1280", "720", "2304", "1152", "color=#ff4d94", "width=6", "@s1"],
        )

        arrow = self.translator.translate(
            {
                "surface_id": "surf-video",
                "actor_id": "guest-peer",
                "kind": "arrow",
                "u1": 0.2,
                "v1": 0.2,
                "u2": 0.5,
                "v2": 0.5,
                "label": "Look here",
                "item_id": "a1",
            },
            peer_acl_mode="draw",
        )
        self.assertEqual(
            arrow["draw_lines"][0].split()[:5],
            ["arrow", "512", "288", "1280", "720"],
        )
        self.assertIn('"Look here"', arrow["draw_lines"][0])

        cursor = self.translator.translate(
            {"surface_id": "surf-video", "actor_id": "guest-peer", "kind": "cursor", "u": 0.5, "v": 0.5},
            peer_acl_mode="draw",
        )
        put_payload = next(p for p in cursor["socket_payloads"] if p["op"] == "put")
        self.assertEqual(put_payload["x"], 960.0)
        self.assertEqual(put_payload["y"], 500.0)
        self.assertEqual(put_payload["made_by"], "guest-peer")

        erase = self.translator.translate(
            {"surface_id": "surf-video", "actor_id": "guest-peer", "kind": "erase", "item_id": "s1"},
            peer_acl_mode="draw",
        )
        self.assertEqual(erase["draw_lines"], ["erase @s1"])

    def test_real_unix_socket_dispatch_and_cross_process_e2e_bridge(self) -> None:
        # Spin up a real fake xdive control Unix socket
        with tempfile.TemporaryDirectory() as tmpdir:
            sock_path = Path(tmpdir) / "control-8765.sock"
            received: list[dict] = []
            stop_flag = threading.Event()

            srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            srv.bind(str(sock_path))
            srv.listen(8)
            srv.settimeout(0.2)

            def serve_fake_xdive() -> None:
                while not stop_flag.is_set():
                    try:
                        conn, _ = srv.accept()
                    except socket.timeout:
                        continue
                    except OSError:
                        break
                    with conn:
                        data = b""
                        while not data.endswith(b"\n"):
                            chunk = conn.recv(65536)
                            if not chunk:
                                break
                            data += chunk
                        if data:
                            req = json.loads(data.decode("utf-8").strip())
                            received.append(req)
                            conn.sendall((json.dumps({"value": "ok", "op": req.get("op")}) + "\n").encode("utf-8"))

            t_sock = threading.Thread(target=serve_fake_xdive, daemon=True)
            t_sock.start()

            # Launch real Node signal_server.mjs in subprocess with --create-room
            node_proc = subprocess.Popen(
                [
                    "node",
                    str(DO_WORK / "signal_server.mjs"),
                    "--host",
                    "127.0.0.1",
                    "--port",
                    "0",
                    "--create-room",
                    "--host-actor",
                    "host-user",
                    "--peer-actor",
                    "guest-peer",
                    "--peer-acl",
                    "draw",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )

            bridge_proc = None
            try:
                # Read startup JSON (pretty-printed across lines until closing '}')
                assert node_proc.stdout is not None
                lines = []
                brace_depth = 0
                for line in node_proc.stdout:
                    lines.append(line)
                    brace_depth += line.count("{") - line.count("}")
                    if brace_depth == 0 and lines:
                        break
                boot = json.loads("".join(lines))
                base_url = boot["listening"]["url"]
                room_id = boot["room_id"]
                host_token = boot["host_token"]
                guest_token = boot["peer_token"]

                # Host publishes surface
                capture_bridge.http_json(
                    f"{base_url}/rooms/{room_id}/surfaces",
                    method="POST",
                    token=host_token,
                    payload={
                        "surface_id": "surf-studio",
                        "kind": "display",
                        "title": "27 Studio Display",
                        "width": 2560,
                        "height": 1440,
                        "bounds": {
                            "origin_x": 0,
                            "origin_y": 0,
                            "width_pt": 2560,
                            "height_pt": 1440,
                            "backing_scale": 2,
                            "stream_w": 2560,
                            "stream_h": 1440,
                        },
                        "acl_mode": "draw",
                    },
                )

                # Start Python capture_bridge.py subscribing to SSE & forwarding to fake xdive Unix socket
                bridge_proc = subprocess.Popen(
                    [
                        sys.executable,
                        str(DO_WORK / "capture_bridge.py"),
                        "--signal-url",
                        base_url,
                        "--room-id",
                        room_id,
                        "--token",
                        host_token,
                        "--socket",
                        str(sock_path),
                        "--max-events",
                        "3",
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                )
                # Wait deterministically for the bridge to receive room.snapshot before sending peer events
                assert bridge_proc.stdout is not None
                ready_line = bridge_proc.stdout.readline()
                self.assertTrue(ready_line, "capture_bridge exited before connecting to SSE")
                ready_msg = json.loads(ready_line)
                self.assertTrue(ready_msg.get("connected"))
                self.assertIn("surf-studio", ready_msg.get("surfaces", []))

                # Guest joins and draws a circle at (0.5, 0.4)
                capture_bridge.http_json(
                    f"{base_url}/rooms/{room_id}/join",
                    method="POST",
                    token=guest_token,
                    payload={},
                )
                capture_bridge.http_json(
                    f"{base_url}/rooms/{room_id}/draw",
                    method="POST",
                    token=guest_token,
                    payload={
                        "surface_id": "surf-studio",
                        "kind": "circle",
                        "u": 0.5,
                        "v": 0.4,
                        "radius_norm": 0.05,
                        "color": "#00E5FF",
                        "item_id": "guest-e2e",
                    },
                )

                bridge_proc.wait(timeout=8.0)
                bridge_err = bridge_proc.stderr.read() if bridge_proc.stderr else ""
                self.assertEqual(bridge_proc.returncode, 0, f"capture_bridge failed: {bridge_err}")

                act_msgs = [m for m in received if m.get("op") == "act"]
                space_msgs = [m for m in received if m.get("op") == "space_layer_publish"]
                self.assertEqual(len(act_msgs), 1)
                self.assertEqual(act_msgs[0]["client"], "guest-peer")
                # 0.5 * 2560 = 1280, 0.4 * 1440 = 576, 0.05 * 1440 = 72
                self.assertEqual(act_msgs[0]["lines"], ["circle 1280 576 72 color=#00E5FF @guest-e2e"])
                self.assertEqual(len(space_msgs), 1)
                self.assertEqual(space_msgs[0]["actor_id"], "guest-peer")
            finally:
                stop_flag.set()
                srv.close()
                if bridge_proc is not None:
                    if bridge_proc.poll() is None:
                        bridge_proc.terminate()
                        bridge_proc.wait(timeout=3.0)
                    if bridge_proc.stdout:
                        bridge_proc.stdout.close()
                    if bridge_proc.stderr:
                        bridge_proc.stderr.close()
                node_proc.terminate()
                try:
                    node_proc.wait(timeout=3.0)
                except subprocess.TimeoutExpired:
                    node_proc.kill()
                if node_proc.stdout:
                    node_proc.stdout.close()
                if node_proc.stderr:
                    node_proc.stderr.close()


if __name__ == "__main__":
    unittest.main()
