"""A plan made on an old screen is dropped at once: no grace window (V12-1).

Before V12-1 a coordinate line was allowed to post for 1.5 s after the frame it was decided
on, even when the pixels under it had changed. The rule now: a tap whose crop changed is
stale at any age. Rule: the computer-use survey's screen-trust rule ("when in doubt it assumes the screen
changed"; a wrong tap on a changed screen is worse than one extra model call).
"""

import time
from io import BytesIO

from PIL import Image

from freefall.commands import parse_line
from freefall.server.dispatch import stale
from freefall.types import Frame


def jpeg(color: str) -> bytes:
    buf = BytesIO()
    Image.new("RGB", (400, 300), color).save(buf, "JPEG")
    return buf.getvalue()


def test_tap_on_a_crop_changed_0_4_s_ago_is_stale():
    old = Frame(jpeg("white"), 400, 300, 10.0, seq=5)
    new = Frame(jpeg("black"), 400, 300, 10.4, seq=6)
    cmd = parse_line("click 250 120")
    started = time.perf_counter()
    result = stale(cmd, old, new)
    elapsed_ms = (time.perf_counter() - started) * 1000
    print(f"stale() decision: {elapsed_ms:.3f} ms")
    assert result is True


def test_tap_on_an_unchanged_crop_is_not_stale():
    old = Frame(jpeg("white"), 400, 300, 10.0, seq=5)
    new = Frame(jpeg("white"), 400, 300, 10.4, seq=6)
    assert stale(parse_line("click 250 120"), old, new) is False


def test_type_line_is_never_stale_checked():
    old = Frame(jpeg("white"), 400, 300, 10.0, seq=5)
    new = Frame(jpeg("black"), 400, 300, 10.4, seq=6)
    assert stale(parse_line('type "hello"'), old, new) is False
