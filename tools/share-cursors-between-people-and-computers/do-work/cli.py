"""The cursor tool's commands, for the AI, the person and the sync.

  python3 -I cli.py read [--actor NAME] [--live]        every cursor row, as JSON
  python3 -I cli.py target                              the person's newest live cursor point ("my cursor")
  python3 -I cli.py send --outbox DIR                   name this computer's person rows in DIR (replaced on change)
  python3 -I cli.py receive --source DIR --name NAME    take a named thing from DIR and keep its rows

Store: CURSOR_ROWS_FILE, else ~/.freefall/cursors.sqlite. This computer's name: CURSOR_COMPUTER, else the host name.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import rows
import sync

SETTINGS = json.loads((Path(__file__).resolve().parents[1] / "read-data" / "settings.json").read_text(encoding="utf-8"))


def person_name() -> str:
    """The signed-in person's name from data (read-data/settings.json person.name); until a person row supplies it,
    the label reads person.name_missing_label."""
    return SETTINGS["person"]["name"] or SETTINGS["person"]["name_missing_label"]


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="share-cursors")
    sub = p.add_subparsers(dest="command", required=True)
    r = sub.add_parser("read")
    r.add_argument("--actor")
    r.add_argument("--live", action="store_true")
    sub.add_parser("target")
    s = sub.add_parser("send")
    s.add_argument("--outbox", required=True, type=Path)
    v = sub.add_parser("receive")
    v.add_argument("--source", required=True, type=Path)
    v.add_argument("--name", required=True)
    args = p.parse_args(argv)

    conn = rows.open_store()
    try:
        if args.command == "read":
            print(json.dumps(rows.read(conn, actor=args.actor, live_only=args.live), indent=1))
            return 0
        if args.command == "target":
            row = rows.newest_person_row(conn)
            if row is None:
                print(json.dumps({"refused": "no live person cursor; the act does not guess a point"}))
                return 1
            print(json.dumps({"actor": row["actor"], "label": row["label"], "x": row["x"], "y": row["y"],
                              "age_s": row["age_s"], "pinched": row["pinched"]}, indent=1))
            return 0
        if args.command == "send":
            out = sync.send(conn, args.outbox, person_name(), rows.this_computer())
            print(json.dumps(out, indent=1))
            return 0
        out = sync.receive(conn, args.source, args.name)
        print(json.dumps(out, indent=1))
        return 0 if out["state"] == "kept" else 1
    finally:
        conn.close()


if __name__ == "__main__":
    sys.exit(main())
