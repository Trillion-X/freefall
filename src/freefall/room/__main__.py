"""python3 -m freefall.room render | serve [PORT] | comment TEXT | steps [DAY] | ask QUESTION

render   writes data_dir/room/index.html (no comment box) and prints its path.
serve    serves the room on 127.0.0.1 (default port 8768) with the comment box.
comment  keeps TEXT as the person's comment on the live edit (a conversation row with how=comment).
steps    prints the day's step rows as JSON lines.
ask      prints the answer about the newest step from the step rows, and the point the cursor goes to.
data_dir is FREEFALL_DATA_DIR, else ~/.freefall.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

from .ask import answer
from .comments import keep_comment
from .page import render
from .serve import serve
from .step_log import StepLog


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python3 -m freefall.room")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("render")
    srv = sub.add_parser("serve")
    srv.add_argument("port", nargs="?", type=int, default=8768)
    comment = sub.add_parser("comment")
    comment.add_argument("text")
    steps = sub.add_parser("steps")
    steps.add_argument("day", nargs="?")
    ask = sub.add_parser("ask")
    ask.add_argument("question")
    args = parser.parse_args(argv)
    data_dir = Path(os.environ.get("FREEFALL_DATA_DIR") or Path.home() / ".freefall").expanduser()
    if args.cmd == "render":
        print(render(data_dir))
    elif args.cmd == "serve":
        serve(data_dir, args.port)
    elif args.cmd == "comment":
        keep_comment(data_dir, args.text)
        print("comment kept")
    elif args.cmd == "steps":
        for row in StepLog(data_dir).read(args.day):
            print(json.dumps(row, ensure_ascii=False))
    elif args.cmd == "ask":
        print(json.dumps(answer(args.question, StepLog(data_dir).read()), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
