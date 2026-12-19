# tools/share-live-screens-and-surfaces/

FaceTime-simple live screen & multi-surface sharing for two computers anywhere on Earth — **direct WebRTC P2P over UDP**, infinite switchable surfaces, fail-closed `view / draw / control` ACLs, and pixel-locked remote drawing straight onto the host's real macOS desktop.

Zero external npm/pip dependencies. Zero Tailscale or same-Wi-Fi requirement. Zero SSH/FRP TCP tunneling of live 60fps video. Apache-2.0 clean.

## Architecture

1. **Direct WebRTC P2P (`RTCPeerConnection` + STUN/ICE UDP + configurable TURN/SFU fallback in `read-data/surface-policies.json`):**
   - Video + optional audio flow directly peer-to-peer on WebRTC `MediaStream` tracks (`getDisplayMedia` / `ScreenCaptureKit`).
   - Cursors flow on an unreliable, unordered `RTCDataChannel` (`xdive-cursors`, `ordered: false, maxRetransmits: 0`) for jitter-free 60fps pointers.
   - Drawings (freehand strokes, circles, arrows, labels), surface switches, and layer visibility toggles flow on a reliable ordered `RTCDataChannel` (`xdive-control`, `ordered: true`).
2. **Tiny Stateless Signaling Room (`do-work/signal_server.mjs`):**
   - Pure Node built-in HTTP + SSE server that runs on ANY public HTTPS URL (self-hosted or cloud) or `127.0.0.1` for local tests.
   - Introduces peers via HMAC-SHA256 signed capability tokens (`v1.<payload>.<sig>`), exchanges WebRTC SDP offers/answers & ICE candidates, and also provides an optional HTTP/SSE frame-stream fallback for headless/native capture bridges and automated tests.
   - Transport ways, STUN/TURN servers, SFU endpoints, and optional signaling origins live strictly in `read-data/surface-policies.json`.
3. **Pixel-Locked Coordinate Bridge (`do-work/surface_coords.mjs` + `do-work/surface_coords.py`):**
   - 100% deterministic math with JS/Python parity mapping any aspect-ratio / letterboxed (`object-fit: contain`) viewer canvas → normalized `(u, v) ∈ [0.0, 1.0]²` → host logical screen points, Retina `backingScale` pixels, multi-monitor negative origins, and cropped window bounds (`<0.5 px` accuracy).
4. **Host Desktop Overlay Bridge (`do-work/capture_bridge.py`):**
   - Translates incoming remote `(u, v)` cursor/stroke/circle/arrow/erase events into exact `xdive` control-socket payloads (`~/.xdive/control-8765.sock`: `act` draw lines for `DrawOverlay.swift`, `put` cursor pins, and `space_layer_publish` rows on each actor's own toggleable layer).
5. **Fail-Closed ACLs & Universal Actor Parity:**
   - Every actor (`person`, `ai`, `script`) is one kind of actor (`made_by` / `actor_kind` is a recorded fact, never an authorization branch).
   - `view`: watch & switch surfaces only — refuses cursors, drawings, and control.
   - `draw`: live cursor & drawings strictly on the actor's own toggleable layer — never touches host clicks or keyboard.
   - `control`: refused unless the actor holds BOTH a signed `control` grant AND an active, non-expired, explicit per-session host approval record. Instant revocation removes the actor and hides their layer.

## Quickstart (2 Macs Anywhere on Earth)

Start the signaling room on any public HTTPS host (or reverse-proxy `port 8788` behind HTTPS):

```bash
node do-work/signal_server.mjs \
  --host 0.0.0.0 --port 8788 \
  --public-url https://signal.example.com \
  --create-room --host-actor host --peer-actor guest --peer-acl draw
```

1. **Host Computer:** Open the printed `host_url` in Safari/Chrome/Dia, click **+ Share Screen / Window** (add as many displays or windows as you want), and optionally run `python3 do-work/capture_bridge.py --signal-url https://signal.example.com --room-id <room_id> --token <host_token>` so the remote peer's strokes draw straight on your real macOS desktop via `xdive` (`~/.xdive/control-8765.sock`).
2. **Remote Peer:** Open the printed `peer_join_url` in any browser — direct WebRTC P2P connects automatically, switch between shared surfaces in the top Liquid Glass bar, and draw pixel-locked circles/strokes right on the host's screen.

## Running Tests

```bash
node --test test/surface.test.mjs
python3 -m unittest discover -s test -p 'test_*.py' -v
```
