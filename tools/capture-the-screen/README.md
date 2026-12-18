# capture-the-screen

Screen capture for an AI's eyes: grab one display (ScreenCaptureKit on macOS 14+, mss elsewhere), keep only changed
frames (change gate with a heartbeat), downscale, JPEG-encode, and push them into a frame ring that readers can wait on.
Also lists displays and the cursor position (Quartz on macOS, Win32 on Windows).

Python package: `do-work/capture_the_screen/` (import it with `do-work` on sys.path).

- `backends.py` grab one display: `make_backend`, `SCKBackend`, `MSSBackend`, `CaptureError`
- `capturer.py` the capture loop (`Capturer`), with an injected clock that has `now()`
- `gate.py` `ChangeGate`, `fit_size`, `downscale`, `encode_jpeg`, `diff_score`
- `ring.py` `FrameRing`: ring of frames, `wait_first`, `wait_change_after`, `shows_after`, `META_GRACE_S`
- `displays.py` / `displays_win.py` `list_displays`, `cursor_position`, `display_at`, `pick_display`
- `types.py` `DisplayGeometry`, `Frame`, `Clock` (the tool's own small types)

Run once to prove it on a Mac (Screen Recording permission for the app that runs it):

    uv run --with pyobjc-framework-ScreenCaptureKit --with mss python do-work/capture-once.py OUT.png

Moved from Freefall src/freefall/capture (Freefall tools/capture-the-screen is its copy).
