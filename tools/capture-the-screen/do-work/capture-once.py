"""Grab the chosen display once through the capture-the-screen backend and write the picture as a PNG.

usage: capture-once.py OUT.png [display_index]   (0 = display under the cursor, 1..N = sorted list, main first)
Prints the saved size and one pixel region so the reader can check the grab against the screen."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from capture_the_screen.backends import make_backend  # noqa: E402
from capture_the_screen.displays import pick_display  # noqa: E402
from capture_the_screen.gate import fit_size  # noqa: E402


def main(argv: list[str]) -> int:
    out = Path(argv[1])
    index = int(argv[2]) if len(argv) > 2 else 0
    display = pick_display(index)
    backend = make_backend("auto")
    max_edge = 1280
    img = backend.grab(display, max_edge)
    img.save(out, format="PNG")
    print(f"backend={backend.name} display={display.display_id} geometry_pt={display.width_pt}x{display.height_pt} "
          f"scale={display.scale} grabbed={img.width}x{img.height} expected={fit_size(int(display.width_pt * display.scale), int(display.height_pt * display.scale), max_edge)}")
    x, y = img.width // 2, img.height // 2
    print(f"saved={out} pixel_center_rgb={img.convert('RGB').getpixel((x, y))} at=({x},{y})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
