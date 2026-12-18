"""Thin glue wiring canonical tool-registry tools/capture-the-screen into xdive.

Zero resolution-tier math, coordinate math, retry backoff, or frame-diff/ring-buffer
logic lives here: every call delegates directly to canonical:
- `capture_the_screen.policy` (adaptive 1024/1280px resolution, 0-1000 coordinate mapping,
  and click-retry backoff driven by `read-data/capture-policy.json`)
- `capture_the_screen.ring_buffer` (`ChangedFrameRingBuffer` 30-60 Hz local capture ->
  1-2 FPS duplex cloud Live session keyframe pacing)
"""

from __future__ import annotations

import importlib
import os
import sys
from pathlib import Path
from typing import Any

from PIL import Image

from . import tools_root
from .types import DisplayGeometry, Frame

_TOOL_NAME = "capture-the-screen"
_POLICY_MARKER = Path("do-work") / "capture_the_screen" / "policy.py"
_POLICY_DATA_REL = Path("read-data") / "capture-policy.json"
_RELOADABLE_SUBMODULES = (
    "capture_the_screen.policy",
    "capture_the_screen.ring_buffer",
    "capture_the_screen.capturer",
)


def capture_tool_root(*, require_policy: bool = True) -> Path:
    """Locate canonical tools/capture-the-screen via tools_root or FREEFALL_TOOL_REGISTRY."""
    env_reg = os.environ.get("FREEFALL_TOOL_REGISTRY")
    bundled = tools_root.root() / _TOOL_NAME
    candidates: list[Path] = []
    if env_reg:
        candidates.append(Path(env_reg) / "tools" / _TOOL_NAME)
    candidates.append(bundled)
    if not env_reg:
        candidates.append(Path.home() / "dev" / "tool-registry" / "tools" / _TOOL_NAME)

    for root in candidates:
        if require_policy:
            if (root / _POLICY_MARKER).is_file():
                return root.resolve()
        elif (root / "do-work" / "capture_the_screen").is_dir():
            return root.resolve()

    searched = ", ".join(str(c) for c in candidates)
    raise FileNotFoundError(f"canonical {_TOOL_NAME} tool not found in: {searched}")


def policy_path() -> Path:
    """Return the canonical read-data/capture-policy.json path."""
    path = capture_tool_root(require_policy=True) / _POLICY_DATA_REL
    if not path.is_file():
        raise FileNotFoundError(f"canonical capture-policy.json not found at {path}")
    return path


def ensure_canonical_capture_tool() -> Path:
    """Put the canonical capture-the-screen package on sys.path / package __path__."""
    root = capture_tool_root(require_policy=True)
    do_work = str(root / "do-work")
    pkg_dir = str(root / "do-work" / "capture_the_screen")

    if do_work in sys.path:
        if sys.path[0] != do_work:
            sys.path.remove(do_work)
            sys.path.insert(0, do_work)
    else:
        sys.path.insert(0, do_work)

    pkg = sys.modules.get("capture_the_screen")
    if pkg is not None:
        pkg_path = list(getattr(pkg, "__path__", []))
        if not pkg_path or pkg_path[0] != pkg_dir:
            if pkg_dir in pkg.__path__:
                pkg.__path__.remove(pkg_dir)
            pkg.__path__.insert(0, pkg_dir)
            # Keep capture_the_screen.types intact so DisplayGeometry/Frame identity holds,
            # while dropping any stale bindings loaded from an older bundled copy.
            for sub in _RELOADABLE_SUBMODULES:
                mod = sys.modules.get(sub)
                mod_file = getattr(mod, "__file__", "") if mod is not None else ""
                if mod is not None and not str(mod_file).startswith(pkg_dir):
                    del sys.modules[sub]
    return root


def policy_module() -> Any:
    """Import and return canonical capture_the_screen.policy."""
    ensure_canonical_capture_tool()
    return importlib.import_module("capture_the_screen.policy")


def ring_buffer_module() -> Any:
    """Import and return canonical capture_the_screen.ring_buffer."""
    ensure_canonical_capture_tool()
    return importlib.import_module("capture_the_screen.ring_buffer")


def capturer_module() -> Any:
    """Import and return canonical capture_the_screen.capturer."""
    ensure_canonical_capture_tool()
    return importlib.import_module("capture_the_screen.capturer")


# ---------------------------------------------------------------- adaptive policy glue
def load_capture_policy(path: Path | str | None = None) -> dict[str, Any]:
    """Load pure DATA capture policy via canonical capture_the_screen.policy."""
    return policy_module().load_capture_policy(path)


def select_resolution(
    mode: str | None = None,
    *,
    task: str | None = None,
    annotate: bool = False,
    detail: bool = False,
    retry_attempt: int = 0,
    policy: dict[str, Any] | None = None,
) -> Any:
    """Select adaptive resolution (1024px routine vs 1280px detail/annotation)."""
    return policy_module().select_resolution(
        mode,
        task=task,
        annotate=annotate,
        detail=detail,
        retry_attempt=retry_attempt,
        policy=policy,
    )


def select_max_edge(
    mode: str | None = None,
    *,
    task: str | None = None,
    annotate: bool = False,
    detail: bool = False,
    retry_attempt: int = 0,
    policy: dict[str, Any] | None = None,
) -> int:
    """Return selected max_edge_px (1024 or 1280) via canonical capture_the_screen.policy."""
    return policy_module().select_max_edge(
        mode,
        task=task,
        annotate=annotate,
        detail=detail,
        retry_attempt=retry_attempt,
        policy=policy,
    )


def normalized_point(x: float, y: float) -> Any:
    """Construct a canonical 0-1000 NormalizedPoint."""
    return policy_module().NormalizedPoint(x, y)


def normalized_box(x1: float, y1: float, x2: float, y2: float) -> Any:
    """Construct a canonical 0-1000 NormalizedBox."""
    return policy_module().NormalizedBox(x1, y1, x2, y2)


def make_coordinate_mapper(policy: dict[str, Any] | None = None) -> Any:
    """Construct canonical 0-1000 CoordinateMapper."""
    return policy_module().CoordinateMapper(policy=policy)


def make_click_retry_policy(policy: dict[str, Any] | None = None) -> Any:
    """Construct canonical ClickRetryPolicy (backoff + resolution escalation)."""
    return policy_module().ClickRetryPolicy(policy=policy)


# ---------------------------------------------------------------- 30-60 Hz ring bridge glue
def make_changed_frame_ring(
    *,
    sample_hz: float | None = None,
    cloud_fps: float | None = None,
    capacity: int | None = None,
    policy: dict[str, Any] | None = None,
    **kwargs: Any,
) -> Any:
    """Construct canonical ChangedFrameRingBuffer (30-60 Hz local -> 1-2 FPS cloud)."""
    return ring_buffer_module().ChangedFrameRingBuffer(
        sample_hz=sample_hz,
        cloud_fps=cloud_fps,
        capacity=capacity,
        policy=policy,
        **kwargs,
    )


def measure_change(prev_thumb: Image.Image | None, curr_thumb: Image.Image, **kwargs: Any) -> Any:
    """Delegate dual-metric thumbnail change measurement to canonical ring_buffer."""
    return ring_buffer_module().measure_change(prev_thumb, curr_thumb, **kwargs)


class DuplexFrameBridge:
    """Thin xdive bridge connecting 30-60 Hz local capture to 1-2 FPS duplex Live sessions.

    All adaptive resolution selection, 0-1000 coordinate mapping, click-retry backoff,
    change detection, coalescing, and cloud FPS pacing execute in canonical
    `capture_the_screen.policy` and `capture_the_screen.ring_buffer`.
    """

    def __init__(
        self,
        *,
        sample_hz: float | None = None,
        cloud_fps: float | None = None,
        capacity: int | None = None,
        policy: dict[str, Any] | None = None,
        ring: Any | None = None,
        resolution_mode: str = "routine",
        **ring_kwargs: Any,
    ):
        self.policy = policy if policy is not None else load_capture_policy()
        self.buffer = make_changed_frame_ring(
            sample_hz=sample_hz,
            cloud_fps=cloud_fps,
            capacity=capacity,
            policy=self.policy,
            **ring_kwargs,
        )
        self.ring = ring
        self.coordinates = make_coordinate_mapper(policy=self.policy)
        self.click_retry = make_click_retry_policy(policy=self.policy)
        self._resolution = select_resolution(resolution_mode, policy=self.policy)

    @property
    def resolution(self) -> Any:
        return self._resolution

    @property
    def sample_hz(self) -> float:
        return self.buffer.sample_hz

    @property
    def cloud_fps(self) -> float:
        return self.buffer.cloud_fps

    @property
    def stats(self) -> dict[str, int]:
        return self.buffer.stats

    def set_resolution(
        self,
        mode: str | None = None,
        *,
        task: str | None = None,
        annotate: bool = False,
        detail: bool = False,
        retry_attempt: int = 0,
    ) -> Any:
        """Switch active capture resolution tier via canonical policy."""
        self._resolution = select_resolution(
            mode,
            task=task,
            annotate=annotate,
            detail=detail,
            retry_attempt=retry_attempt,
            policy=self.policy,
        )
        return self._resolution

    def decide_click_retry(
        self,
        failed_attempt: int,
        failure_reason: str = "no_screen_change",
        *,
        current_mode: str | None = None,
    ) -> Any:
        """Evaluate canonical click-retry backoff and escalate active resolution when retrying."""
        decision = self.click_retry.decide(
            failed_attempt,
            failure_reason,
            current_mode=current_mode or self._resolution.tier,
        )
        if decision.should_retry:
            self._resolution = decision.resolution
        return decision

    def ingest(
        self,
        img: Image.Image,
        t: float,
        *,
        display: DisplayGeometry | None = None,
        resolution_tier: str | None = None,
        meta: dict[str, Any] | None = None,
    ) -> Any:
        """Ingest one local 30-60 Hz frame into canonical ChangedFrameRingBuffer."""
        return self.buffer.ingest(
            img,
            t,
            display=display,
            resolution_tier=resolution_tier or self._resolution.tier,
            meta=meta,
        )

    def next_duplex_frame(
        self,
        now: float,
        *,
        encode: bool = True,
        max_edge: int | None = None,
        jpeg_quality: int | None = None,
        allow_heartbeat: bool = True,
    ) -> Frame | Any | None:
        """Pop the next 1-2 FPS duplex cloud keyframe (and push into `self.ring` if attached)."""
        if self.ring is not None and encode:
            return self.buffer.push_due_to_ring(
                self.ring,
                now,
                max_edge=max_edge,
                jpeg_quality=jpeg_quality,
                allow_heartbeat=allow_heartbeat,
            )
        return self.buffer.next_cloud_frame(
            now,
            encode=encode,
            max_edge=max_edge,
            jpeg_quality=jpeg_quality,
            allow_heartbeat=allow_heartbeat,
        )

    async def send_due_to_live(
        self,
        backend: Any,
        now: float,
        *,
        note: str = "",
        max_edge: int | None = None,
        jpeg_quality: int | None = None,
        allow_heartbeat: bool = True,
    ) -> Frame | None:
        """Emit the next due duplex keyframe and forward it to a LiveBackend."""
        frame = self.next_duplex_frame(
            now,
            encode=True,
            max_edge=max_edge,
            jpeg_quality=jpeg_quality,
            allow_heartbeat=allow_heartbeat,
        )
        if frame is None:
            return None
        sent = await backend.send_frame(frame, note)
        return frame if sent else None

    def pending_count(self) -> int:
        return self.buffer.pending_count()

    def recent_frames(self, n: int = 10) -> list[Any]:
        return self.buffer.recent_frames(n)

    def drain_keyframes(
        self,
        max_items: int | None = None,
        *,
        encode: bool = False,
        max_edge: int | None = None,
        jpeg_quality: int | None = None,
    ) -> list[Any]:
        return self.buffer.drain_keyframes(
            max_items=max_items,
            encode=encode,
            max_edge=max_edge,
            jpeg_quality=jpeg_quality,
        )

    def reset(self) -> None:
        self.buffer.reset()


__all__ = [
    "DuplexFrameBridge",
    "capture_tool_root",
    "capturer_module",
    "ensure_canonical_capture_tool",
    "load_capture_policy",
    "make_changed_frame_ring",
    "make_click_retry_policy",
    "make_coordinate_mapper",
    "measure_change",
    "normalized_box",
    "normalized_point",
    "policy_module",
    "policy_path",
    "ring_buffer_module",
    "select_max_edge",
    "select_resolution",
]
