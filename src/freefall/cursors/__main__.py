"""Run the finger cursors on this Mac with Freefall's overlay (the AI pointers and the finger pointers are drawn by the
agent-cursor overlay in tools/agent-cursor). The tool's own commands (read, target, send, receive) are in the copy:
  python3 -I tools/share-cursors-between-people-and-computers/do-work/cli.py read

  PYTHONPATH=src python3 -m freefall.cursors --seconds 25 [--screenshot PATH --at 15] [--video FILE] [--ai NAME@X,Y]
"""

import argparse
import json
import sys

from ..act.agent_cursor import AgentCursor
from . import fingers


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="freefall.cursors")
    p.add_argument("--seconds", type=float, default=20.0)
    p.add_argument("--screenshot")
    p.add_argument("--at", type=float, default=0.0)
    p.add_argument("--video")
    p.add_argument("--camera", type=int)
    p.add_argument("--ai", action="append", default=[], metavar="NAME@X,Y")
    args = p.parse_args(argv)
    pins = []
    for spec in args.ai:
        name, _, xy = spec.partition("@")
        x, _, y = xy.partition(",")
        pins.append((name, float(x), float(y)))
    overlay = AgentCursor()
    overlay.start()
    result = fingers.run(fingers.self_name(), args.seconds, fingers.SETTINGS["mode"], args.screenshot, args.at,
                         None, overlay, args.camera, args.video, pins)
    print(json.dumps(result, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
