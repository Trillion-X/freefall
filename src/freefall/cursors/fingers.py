"""Finger cursors from the Mac camera: each tracked fingertip is its own cursor row.

Per camera frame (MediaPipe gesture recognizer, the model the Workshop's act-on-what-any-device-sees kept by
BLAKE3 in the person's cache folder, see settings.json):
- every fingertip of every tracked hand is a row `<person>:<hand>-<finger>` (source finger, actor the person);
- a finger touching the thumb is a pinch, and a pinch is a click (each rising edge adds one to the row's clicks);
- a pinch over a live AI cursor row grabs it: the AI cursor follows the pinched finger until the pinch is let go,
  and every AI act refuses while it is held (server/hands.py, the person's hand wins);
- the camera picture is mapped onto the main screen, mirrored (the camera faces the person), in top-left points.
Mode `virtual` draws the pointers in the overlay (tools/agent-cursor) only. Mode `system` also posts the real
pointer with Quartz from the index finger of the right hand.

Run (the person in front of the camera; the name comes from settings.json, no argument):
  python3 -I -m freefall.cursors.fingers --seconds 20
  python3 -I -m freefall.cursors.fingers --seconds 12 --screenshot OUT.png --at 8
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

import blake3
import cv2
import mediapipe as mp
from mediapipe.tasks import python as mp_tasks
from mediapipe.tasks.python import vision

from ..act.agent_cursor import AgentCursor
from . import rows

SETTINGS = json.loads(Path(__file__).with_name("settings.json").read_text(encoding="utf-8"))
FINGERS = SETTINGS["fingertips"]  # name -> landmark index
THUMB = FINGERS["thumb"]


def self_name() -> str:
    """The signed-in person's name for the cursor label, from data. settings.json `person.name` holds it once a
    person row supplies it; while it is null the label reads `person.name_missing_label` (finding for V26)."""
    return SETTINGS["person"]["name"] or SETTINGS["person"]["name_missing_label"]


def model_path() -> Path:
    """The gesture model kept once in the cache folder by its BLAKE3 name. Refused when the file is not that model."""
    m = SETTINGS["model"]
    folder = Path(os.environ.get("MODEL_CACHE") or Path.home() / "Library" / "Caches" / m["cache_name"])
    path = folder / m["blake3"] / m["file"]
    if not path.exists():
        raise SystemExit(f"gesture model is not in the cache at {path}; nothing was started")
    if blake3.blake3(path.read_bytes()).hexdigest() != m["blake3"]:
        raise SystemExit(f"{path} is not the model its settings row names (BLAKE3 differs); nothing was started")
    return path


def screen_bounds() -> tuple[float, float, float, float]:
    import Quartz as Q

    r = Q.CGDisplayBounds(Q.CGMainDisplayID())
    return r.origin.x, r.origin.y, r.size.width, r.size.height


def _dist(a, b, aspect: float) -> float:
    dx = (a.x - b.x) * aspect
    dy = a.y - b.y
    return (dx * dx + dy * dy) ** 0.5


def _post_system(kind: str, x: float, y: float) -> None:
    import Quartz as Q

    kinds = {
        "move": Q.kCGEventMouseMoved,
        "down": Q.kCGEventLeftMouseDown,
        "up": Q.kCGEventLeftMouseUp,
        "drag": Q.kCGEventLeftMouseDragged,
    }
    ev = Q.CGEventCreateMouseEvent(None, kinds[kind], (x, y), Q.kCGMouseButtonLeft)
    Q.CGEventPost(Q.kCGHIDEventTap, ev)


class FingerTracker:
    def __init__(self, person: str, mode: str, overlay: AgentCursor | None, db_path: str | None):
        self.person = person
        self.mode = mode
        self.overlay = overlay
        self.conn = rows.open_store(db_path)
        self.computer = rows.this_computer()
        self.bounds = screen_bounds()
        self.smooth: dict[str, tuple[float, float]] = {}
        self.pinched: dict[str, bool] = {}
        self.clicks: dict[str, int] = {}
        self.grabs: dict[str, str] = {}  # person cursor id -> AI row id it holds
        self.grab_radius = SETTINGS["grab_radius_points"]
        self.alpha = SETTINGS["smooth"]
        self.close = SETTINGS["pinch"]["close"]
        self.open = SETTINGS["pinch"]["open"]
        self.system_down = False
        self.frame_ms: list[float] = []
        self.hands_seen = 0
        self.frames = 0
        self.rows_written = 0
        self.grab_events: list[dict] = []

    def cursor_id(self, hand: str, finger: str) -> str:
        return f"{self.person}:{hand}-{finger}"

    def label(self, hand: str, finger: str) -> str:
        return f"{self.person} {hand.lower()} {finger}"

    def _to_screen(self, lm) -> tuple[float, float]:
        x0, y0, w, h = self.bounds
        return x0 + (1.0 - lm.x) * w, y0 + lm.y * h  # mirrored: the camera faces the person

    def _ai_rows_near(self, x: float, y: float) -> list[dict]:
        found = []
        for r in rows.read(self.conn, live_only=True):
            if r["actor_kind"] != "ai" or r["held_by"] is not None or r["x"] is None:
                continue
            d = ((r["x"] - x) ** 2 + (r["y"] - y) ** 2) ** 0.5
            if d <= self.grab_radius:
                found.append((d, r))
        return [r for _, r in sorted(found, key=lambda t: t[0])]

    def step(self, result, width: int, height: int, now: float) -> None:
        aspect = width / height
        batch: list[dict] = []
        seen_ids: set[str] = set()
        for hi, lms in enumerate(result.hand_landmarks):
            self.hands_seen += 1
            hand = result.handedness[hi][0].category_name[0]  # 'L' or 'R' (camera's view, mirrored)
            scale = max(_dist(lms[0], lms[9], aspect), 1e-6)  # wrist to middle knuckle
            for finger, idx in FINGERS.items():
                cid = self.cursor_id(hand, finger)
                seen_ids.add(cid)
                tip = lms[idx]
                sx, sy = self._to_screen(tip)
                if cid in self.smooth:
                    ox, oy = self.smooth[cid]
                    sx, sy = self.alpha * sx + (1 - self.alpha) * ox, self.alpha * sy + (1 - self.alpha) * oy
                self.smooth[cid] = (sx, sy)

                was = self.pinched.get(cid, False)
                pinch_now = False
                if finger != "thumb":
                    ratio = _dist(lms[THUMB], tip, aspect) / scale
                    pinch_now = ratio < self.close or (was and ratio < self.open)
                self.pinched[cid] = pinch_now
                if pinch_now and not was:
                    self.clicks[cid] = self.clicks.get(cid, 0) + 1
                    self._on_press(cid, sx, sy)
                if was and not pinch_now:
                    self._on_release(cid, sx, sy)
                if cid in self.grabs and pinch_now:
                    ai_id = self.grabs[cid]
                    rows.move_held(self.conn, ai_id, sx, sy, cid)
                    if self.overlay is not None:
                        self.overlay.move(ai_id.removeprefix("ai:"), sx, sy, f"held by {self.person}")

                text = "pinch = click" if pinch_now else ""
                if self.overlay is not None:
                    self.overlay.move(self.label(hand, finger), sx, sy, text)
                batch.append({
                    "id": cid, "actor": self.person, "actor_kind": "person", "source": "finger",
                    "computer": self.computer, "mode": self.mode, "x": sx, "y": sy,
                    "colour": rows.colour_for(cid), "label": self.label(hand, finger),
                    "pinched": pinch_now, "clicks": self.clicks.get(cid, 0), "held_by": None,
                })
                if self.mode == "system" and hand == "R" and finger == "index":
                    self._system_pointer(sx, sy, pinch_now, was)
        # A finger no longer tracked stops being a pointer: its pinch ends with it.
        for cid in list(self.pinched):
            if cid not in seen_ids and self.pinched[cid]:
                self.pinched[cid] = False
                if cid in self.grabs:
                    self._on_release(cid, *self.smooth.get(cid, (0.0, 0.0)))
        rows.put_many(self.conn, batch)
        self.rows_written += len(batch)

    def keep_ai_row(self, agent: str, x: float, y: float) -> None:
        """Keep a pinned AI pointer's row live (its writer updates it every frame, as an act does)."""
        rows.put(self.conn, rows.ai_row(agent, x, y))

    def _system_pointer(self, x: float, y: float, pinch_now: bool, was: bool) -> None:
        if pinch_now and not was:
            _post_system("down", x, y)
            self.system_down = True
        elif was and not pinch_now and self.system_down:
            _post_system("up", x, y)
            self.system_down = False
        elif self.system_down:
            _post_system("drag", x, y)
        else:
            _post_system("move", x, y)

    def _on_press(self, cid: str, x: float, y: float) -> None:
        near = self._ai_rows_near(x, y)
        if not near:
            return
        ai = near[0]
        self.grabs[cid] = ai["id"]
        rows.move_held(self.conn, ai["id"], x, y, cid)
        self.grab_events.append({"event": "grab", "by": cid, "ai": ai["actor"], "at": [round(x), round(y)]})

    def _on_release(self, cid: str, x: float, y: float) -> None:
        ai_id = self.grabs.pop(cid, None)
        if ai_id is not None:
            rows.move_held(self.conn, ai_id, x, y, None)
            self.grab_events.append({"event": "let go", "by": cid, "ai": ai_id, "at": [round(x), round(y)]})

    def summary(self, store: str) -> dict:
        ms = self.frame_ms
        return {
            "frames": self.frames,
            "hand_detections": self.hands_seen,
            "rows_written": self.rows_written,
            "clicks": dict(self.clicks),
            "grab_events": self.grab_events,
            "frame_ms_p50": round(statistics.median(ms), 1) if ms else None,
            "frame_ms_p95": round(sorted(ms)[int(0.95 * (len(ms) - 1))], 1) if ms else None,
            "store": store,
        }


def run(person: str, seconds: float, mode: str, screenshot: str | None, at: float, db_path: str | None,
        virtual_overlay: bool, camera: int | None, video: str | None = None,
        ai_pins: list[tuple[str, float, float]] | None = None) -> dict:
    model = model_path()
    options = vision.GestureRecognizerOptions(
        base_options=mp_tasks.BaseOptions(model_asset_path=str(model)),
        running_mode=vision.RunningMode.VIDEO,
        num_hands=SETTINGS["hands"],
        min_hand_detection_confidence=0.5,
        min_hand_presence_confidence=0.5,
        min_tracking_confidence=0.5,
    )
    recognizer = vision.GestureRecognizer.create_from_options(options)
    cam = SETTINGS["camera"]
    if video is not None:
        # A recording stands in for the camera (the person was not in front of it): its frames are read in order.
        cap = cv2.VideoCapture(video)
    else:
        cap = cv2.VideoCapture(cam["index"] if camera is None else camera, cv2.CAP_AVFOUNDATION)
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, cam["width"])
        cap.set(cv2.CAP_PROP_FRAME_HEIGHT, cam["height"])
    if not cap.isOpened():
        raise SystemExit("the camera did not open; nothing was started")
    fps = (cap.get(cv2.CAP_PROP_FPS) or 30.0) if video is not None else 30.0
    overlay = None
    if virtual_overlay:
        overlay = AgentCursor()
        overlay.start()
    tracker = FingerTracker(person, mode, overlay, db_path)
    t0 = time.monotonic()
    shot_done = screenshot is None
    try:
        while True:
            now = time.monotonic() - t0
            if now >= seconds:
                break
            ok, frame = cap.read()
            if not ok:
                if video is not None:
                    break  # the recording ended
                raise SystemExit("the camera stopped giving frames")
            h, w = frame.shape[:2]
            t_frame = time.perf_counter()
            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            image = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
            result = recognizer.recognize_for_video(image, int(now * 1000))
            tracker.step(result, w, h, now)
            for name, px, py in ai_pins or []:
                # An AI pointer held in place for the run: with the overlay, overlay.move also writes its row.
                if overlay is not None:
                    overlay.move(name, px, py, "AI pointer")
                else:
                    tracker.keep_ai_row(name, px, py)
            tracker.frames += 1
            if video is not None:
                # A recording plays at its own pace, so a screenshot time means the same moment as in the clip.
                wait = tracker.frames / fps - (time.monotonic() - t0)
                if wait > 0:
                    time.sleep(wait)
            tracker.frame_ms.append((time.perf_counter() - t_frame) * 1000)
            if not shot_done and now >= at:
                subprocess.run(["screencapture", "-x", screenshot], check=True)
                shot_done = True
    finally:
        cap.release()
        recognizer.close()
        tracker.conn.close()
        if overlay is not None:
            overlay.close()
    out = tracker.summary(str(Path(db_path) if db_path else rows.default_path()))
    if screenshot and not shot_done:
        out["screenshot"] = "not taken: the run ended before the screenshot time"
    return out


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="freefall.cursors.fingers", description=__doc__.split("\n")[0])
    p.add_argument("--seconds", type=float, default=20.0)
    p.add_argument("--mode", choices=["virtual", "system"], default=SETTINGS["mode"])
    p.add_argument("--no-overlay", action="store_true", help="write rows only, draw nothing")
    p.add_argument("--screenshot", help="save the screen to this PNG once")
    p.add_argument("--at", type=float, default=0.0, help="seconds into the run when the screenshot is taken")
    p.add_argument("--db", help="cursor store path (default: FREEFALL_DATA_DIR/cursors.sqlite)")
    p.add_argument("--camera", type=int, help="camera index (default: settings.json camera.index)")
    p.add_argument("--video", help="a recording to read as the camera (used when nobody is in front of the camera)")
    p.add_argument("--ai", action="append", default=[], metavar="NAME@X,Y",
                   help="hold an AI pointer named NAME at screen point X,Y for the run (repeatable)")
    args = p.parse_args(argv)
    pins = []
    for spec in args.ai:
        name, _, xy = spec.partition("@")
        x, _, y = xy.partition(",")
        pins.append((name, float(x), float(y)))
    result = run(self_name(), args.seconds, args.mode, args.screenshot, args.at, args.db,
                 not args.no_overlay, args.camera, args.video, pins)
    print(json.dumps(result, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
