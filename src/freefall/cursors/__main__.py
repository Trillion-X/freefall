"""Read the cursor rows: where each person's and each AI's pointer is now.

  python3 -I -m freefall.cursors read                    every row, as JSON
  python3 -I -m freefall.cursors read --actor PERSON_NAME      one actor's rows (a person's fingers, or an AI's pointer)
  python3 -I -m freefall.cursors read --live             only rows whose writer is still updating them

Each row: id, actor, actor_kind (person|ai), source, computer, mode, x, y (top-left screen points),
colour, label, pinched, clicks, held_by, age_s, live.
"""

from __future__ import annotations

import argparse
import json
import sys

from . import rows


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="freefall.cursors")
    sub = p.add_subparsers(dest="command", required=True)
    r = sub.add_parser("read", help="print the cursor rows as JSON")
    r.add_argument("--actor")
    r.add_argument("--live", action="store_true")
    r.add_argument("--db", help="cursor store path (default: FREEFALL_DATA_DIR/cursors.sqlite)")
    t = sub.add_parser("target", help="print the person's newest live cursor point: where 'my cursor' is")
    t.add_argument("--db", help="cursor store path (default: FREEFALL_DATA_DIR/cursors.sqlite)")
    args = p.parse_args(argv)
    conn = rows.open_store(args.db)
    try:
        if args.command == "target":
            row = rows.newest_person_row(conn)
            if row is None:
                print(json.dumps({"refused": "no live person cursor; the act does not guess a point"}))
                return 1
            print(json.dumps({"actor": row["actor"], "label": row["label"], "x": row["x"], "y": row["y"],
                              "age_s": row["age_s"], "pinched": row["pinched"]}, indent=1))
            return 0
        out = rows.read(conn, actor=args.actor, live_only=args.live)
    finally:
        conn.close()
    print(json.dumps(out, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
