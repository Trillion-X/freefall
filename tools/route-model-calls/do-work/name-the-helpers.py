#!/usr/bin/env python3 -I
"""Print each helper of a reply from its row in src/model-routes.json (the `helpers` block).

A helper with a `route` takes that route's model and url from the route row, so a model is changed in one row only.
Usage: python3 -I do-work/name-the-helpers.py [path-to-model-routes.json]
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PATH = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "src", "model-routes.json")


def resolve(data, dotted):
    """Follow a dotted path such as answer-a-persons-message.router.model; None when it is not a path into the file."""
    node = data
    for key in dotted.split("."):
        if not isinstance(node, dict) or key not in node:
            return None
        node = node[key]
    return node


def main():
    with open(PATH, encoding="utf-8") as handle:
        data = json.load(handle)
    for row in data["helpers"]["rows"]:
        route = row.get("route")
        model = row.get("model")
        url = row.get("url")
        if route:
            target = resolve(data, route)
            if target is None:
                sys.exit(f"helper {row['id']}: route {route} is not a row of {PATH}")
            model = target.get("model")
            url = target.get("url")
        system = row.get("system")
        if isinstance(system, str) and "." in system and not system.startswith("/"):
            resolved = resolve(data, system)
            if isinstance(resolved, str):
                system = resolved
        print(f"helper: {row['id']}")
        print(f"  plain words: {row['plain_words']}")
        print(f"  kind: {row['kind']}")
        print(f"  provider: {row.get('provider')}")
        print(f"  model: {model}")
        if url:
            print(f"  url: {url}")
        print(f"  session: {row.get('session', 'none (no session)')}")
        print(f"  shell: {json.dumps(row.get('shell'), ensure_ascii=False)}")
        print(f"  system: {system}")
    print("reply rules:")
    for rule in data["helpers"]["reply_rules"]:
        print(f"  {rule['id']}: {rule['rule']}")


if __name__ == "__main__":
    main()
