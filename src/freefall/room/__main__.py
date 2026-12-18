"""python3 -m freefall.room render | comment TEXT | steps [DAY]

render   writes data_dir/room/index.html and prints its path (open it in a browser).
comment  keeps TEXT as the person's comment on the live edit (a conversation row the seeds keeper reads).
steps    prints the day's step rows as JSON lines.
data_dir is FREEFALL_DATA_DIR, else ~/.freefall.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

from .comments import keep_comment
from .page import render
from .steps import StepLog


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python3 -m freefall.room")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("render")
    comment = sub.add_parser("comment")
    comment.add_argument("text")
    steps = sub.add_parser("steps")
    steps.add_argument("day", nargs="?")
    args = parser.parse_args(argv)
    data_dir = Path(os.environ.get("FREEFALL_DATA_DIR") or Path.home() / ".freefall").expanduser()
    if args.cmd == "render":
        print(render(data_dir))
    elif args.cmd == "comment":
        keep_comment(data_dir, args.text)
        print("comment kept")
    elif args.cmd == "steps":
        for row in StepLog(data_dir).read(args.day):
            print(json.dumps(row, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
