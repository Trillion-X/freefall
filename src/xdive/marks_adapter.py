"""Thin adapter binding canonical `tools/addressed-marks/do-work/marks_store.py` into xdive.

Replaces the deleted `src/xdive/draw.py` completely:
- Every draw/mark verb, legacy `act` line (`circle ...`, `text ...`, `arrow ...`, `clear`),
  and human toolbar stroke flows into the ONE canonical `AddressedMarksStore` (`tools/addressed-marks`).
- Preserves L101 command-grammar parity for norm1000 scaling, bounds checks, and wire formatting.
- Zero artificial glow by default (`glow: False`); raw direct text by default (`box: False`).
"""

from __future__ import annotations

import re
from typing import Any

from ._budag import load_tool_file

_store_mod = load_tool_file(
    "addressed-marks",
    "do-work/marks_store.py",
    module_name="xdive_canonical_marks_store",
)

AddressedMarksStore = _store_mod.AddressedMarksStore
LEGACY_TOOL_ALIASES = _store_mod.LEGACY_TOOL_ALIASES
legacy_mark_to_operation = _store_mod.legacy_mark_to_operation
load_starting_marks = _store_mod.load_starting_marks
map_points_for_tool = _store_mod.map_points_for_tool

DRAW_VERBS: frozenset[str] = frozenset(
    {
        "circle",
        "box",
        "ellipse",
        "arrow",
        "line",
        "highlight",
        "label",
        "step",
        "card",
        "answer",
        "stroke",
        "text",
        "pen",
        "marker",
        "clear",
        "erase",
    }
)
ELEMENT_DRAW_VERBS: frozenset[str] = frozenset(
    {"el_circle", "el_box", "el_arrow", "el_highlight", "el_label", "el_step", "el_answer"}
)
ALL_DRAW_VERBS: frozenset[str] = DRAW_VERBS | ELEMENT_DRAW_VERBS
DRAW_ALIASES: dict[str, str] = {
    "rect": "box",
    "rectangle": "box",
    "oval": "ellipse",
    "freehand": "stroke",
    "draw": "stroke",
    "segment": "line",
    "highlighter": "highlight",
}
EVENT_KINDS: frozenset[str] = frozenset({"cleared", "dismissed", "moved", "paused"})
_ID = re.compile(r"^@([A-Za-z0-9_.:-]{1,64})$")
_LEGACY_VERBS: frozenset[str] = frozenset({"circle", "arrow", "highlight", "clear"})
_INT_TOK = re.compile(r"^-?\d+$")
_GRID = 1000


class DrawBudget:
    """Lightweight per-turn & kept-mark budget compatible with `voice_turn.brain.loop`."""

    def __init__(self, max_per_turn: int = 32, max_kept: int = 128) -> None:
        self.max_per_turn = max_per_turn
        self.max_kept = max_kept
        self.turn_count = 0
        self.kept_ids: list[str] = []

    def new_turn(self) -> None:
        self.turn_count = 0

    def check(self, cmd: Any = None, now: float = 0.0) -> str | None:
        verb = getattr(cmd, "verb", None)
        if verb in ("clear", "erase"):
            self.cleared()
            return None
        if self.turn_count >= self.max_per_turn:
            return f"draw limit: at most {self.max_per_turn} marks per turn"
        if len(self.kept_ids) >= self.max_kept:
            return f"draw limit: at most {self.max_kept} marks on screen"
        self.turn_count += 1
        mark_id = str((getattr(cmd, "args", {}) or {}).get("id") or f"mark:{self.turn_count}:{len(self.kept_ids)}")
        self.kept_ids.append(mark_id)
        return None

    def cleared(self) -> None:
        self.kept_ids.clear()

    def dismissed(self, ids: list[str]) -> None:
        drop = set(ids)
        self.kept_ids = [i for i in self.kept_ids if i not in drop]

    def release(self, cmd: Any = None) -> None:
        if self.turn_count > 0:
            self.turn_count -= 1
        mark_id = str((getattr(cmd, "args", {}) or {}).get("id") or "")
        if mark_id and mark_id in self.kept_ids:
            self.kept_ids.remove(mark_id)
        elif self.kept_ids:
            self.kept_ids.pop()

    def allow(self, cmd: Any = None, *args: Any, **kwargs: Any) -> bool:
        if getattr(cmd, "verb", None) in ("clear", "erase"):
            return True
        return self.turn_count < self.max_per_turn

    def record(self, cmd: Any = None, *args: Any, **kwargs: Any) -> None:
        if getattr(cmd, "verb", None) not in ("clear", "erase"):
            self.turn_count += 1


def _rejected(raw: str, reason: str, index: int) -> Any:
    import importlib

    cmds = importlib.import_module("voice_turn.commands")
    return cmds.Rejected(raw=raw, reason=reason, index=index)


def _quote(text: str) -> str:
    s = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")
    return f'"{s}"'


def _split_tokens(rest: str) -> list[str]:
    """Tokenize draw args preserving quoted strings."""
    tokens: list[str] = []
    i, n = 0, len(rest)
    while i < n:
        while i < n and rest[i] in " \t,":
            i += 1
        if i >= n:
            break
        if rest[i] in ('"', "'"):
            q = rest[i]
            j = i + 1
            buf: list[str] = []
            while j < n and rest[j] != q:
                if rest[j] == "\\" and j + 1 < n:
                    j += 1
                    ch = rest[j]
                    buf.append("\n" if ch == "n" else ("\t" if ch == "t" else ch))
                else:
                    buf.append(rest[j])
                j += 1
            tokens.append(q + "".join(buf) + q)
            i = j + 1 if j < n else n
        else:
            j = i
            while j < n and rest[j] not in " \t,":
                j += 1
            tokens.append(rest[i:j])
            i = j
    return tokens


def _parse_int(tok: str) -> int | None:
    if _INT_TOK.match(tok):
        return int(tok)
    try:
        f = float(tok)
        if f.is_integer():
            return int(f)
    except ValueError:
        pass
    return None


def _extract_tail(tokens: list[str]) -> tuple[list[str], dict[str, Any]]:
    """Peel trailing `@id`, `keep`, and quoted label from token list."""
    meta: dict[str, Any] = {}
    core: list[str] = []
    for tok in tokens:
        if len(tok) >= 2 and tok[0] in ('"', "'") and tok[-1] == tok[0]:
            meta["label"] = tok[1:-1]
            continue
        m = _ID.match(tok)
        if m:
            meta["id"] = m.group(1)
            continue
        if tok.lower() == "keep":
            meta["keep"] = True
            continue
        if "=" in tok and not _INT_TOK.match(tok):
            k, _, v = tok.partition("=")
            iv = _parse_int(v)
            meta[k.strip()] = iv if iv is not None else v.strip()
            continue
        core.append(tok)
    return core, meta


def _check_bounds(x: int, y: int, in_bounds: Any) -> bool:
    if in_bounds is None:
        return x >= 0 and y >= 0
    return bool(in_bounds(x, y))


def parse(
    verb: str,
    verb_word: str,
    rest: str,
    raw: str,
    index: int,
    in_bounds: Any,
    dims: tuple[int | None, int | None],
    elements: Any,
    Command: Any,
) -> Any:
    """Parse a draw/mark command line with L101 coordinate & bounds validation."""
    norm_verb = DRAW_ALIASES.get(verb.lower(), verb.lower())
    prose_ok = bool(verb_word and verb_word[0].isupper())

    if norm_verb == "clear":
        if rest.strip():
            # "clear the field first" is prose; `clear @id` is valid
            toks = _split_tokens(rest)
            ids = [m.group(1) for t in toks if (m := _ID.match(t))]
            if len(ids) == len(toks) and ids:
                return Command("clear", {"ids": ids}, raw, index)
            return None
        return Command("clear", {}, raw, index)

    tokens = _split_tokens(rest)
    core, meta = _extract_tail(tokens)

    # Element-anchored form: `box #N "label"`, `circle #N`, etc.
    if core and core[0].startswith("#"):
        el_verb = f"el_{norm_verb}"
        if el_verb in ELEMENT_DRAW_VERBS and elements is not None:
            try:
                num = int(core[0][1:])
            except ValueError:
                return _rejected(raw, f"{norm_verb} needs a valid element #N", index)
            el = elements.get(num) if hasattr(elements, "get") else None
            if el is None:
                return _rejected(raw, f"unknown element #{num}", index)
            args = {"el": num, "table": getattr(elements, "table_id", ""), "element": el, **meta}
            return Command(el_verb, args, raw, index)

    nums: list[int] = []
    non_num = False
    for t in core:
        v = _parse_int(t)
        if v is None:
            non_num = True
            break
        nums.append(v)

    if non_num and norm_verb not in ("text", "label", "card", "answer", "erase"):
        return None if (prose_ok or not nums) else _rejected(raw, f"{norm_verb} needs integer coordinates", index)

    if norm_verb == "circle":
        if len(nums) == 0 and prose_ok:
            return None
        if len(nums) != 3:
            return _rejected(raw, "circle needs X Y R", index)
        x, y, r = nums
        if r <= 0:
            return _rejected(raw, "circle needs positive R", index)
        if not _check_bounds(x, y, in_bounds):
            return _rejected(raw, f"circle {x},{y} outside screenshot", index)
        return Command("circle", {"x": x, "y": y, "r": r, **meta}, raw, index)

    if norm_verb in ("arrow", "line"):
        if len(nums) == 0 and prose_ok:
            return None
        if len(nums) != 4:
            return _rejected(raw, f"{norm_verb} needs X1 Y1 X2 Y2", index)
        x1, y1, x2, y2 = nums
        if (x1, y1) == (x2, y2):
            return _rejected(raw, f"{norm_verb} needs two different points", index)
        if not _check_bounds(x1, y1, in_bounds) or not _check_bounds(x2, y2, in_bounds):
            return _rejected(raw, f"{norm_verb} outside screenshot", index)
        return Command(norm_verb, {"x1": x1, "y1": y1, "x2": x2, "y2": y2, **meta}, raw, index)

    if norm_verb in ("highlight", "box", "ellipse"):
        if len(nums) == 0 and prose_ok:
            return None
        if len(nums) != 4:
            return _rejected(raw, f"{norm_verb} needs X Y W H", index)
        x, y, w, h = nums
        if w <= 0 or h <= 0:
            return _rejected(raw, f"{norm_verb} needs positive W H", index)
        if not _check_bounds(x, y, in_bounds):
            return _rejected(raw, f"{norm_verb} {x},{y} outside screenshot", index)
        return Command(norm_verb, {"x": x, "y": y, "w": w, "h": h, **meta}, raw, index)

    if norm_verb == "erase":
        if "id" in meta and not nums:
            return Command("erase", {"id": meta["id"]}, raw, index)
        if len(nums) == 4:
            x, y, w, h = nums
            if w <= 0 or h <= 0:
                return _rejected(raw, "erase needs positive W H", index)
            if not _check_bounds(x, y, in_bounds):
                return _rejected(raw, f"erase {x},{y} outside screenshot", index)
            return Command("erase", {"x": x, "y": y, "w": w, "h": h, **meta}, raw, index)
        return None if prose_ok else _rejected(raw, "erase needs @id or X Y W H", index)

    if norm_verb in ("pen", "marker"):
        if len(nums) < 4 or len(nums) % 2 != 0:
            return None if (len(nums) == 0 and prose_ok) else _rejected(raw, f"{norm_verb} needs X Y DX DY ...", index)
        x, y = nums[0], nums[1]
        if not _check_bounds(x, y, in_bounds):
            return _rejected(raw, f"{norm_verb} {x},{y} outside screenshot", index)
        moves: list[list[int]] = []
        cx, cy = x, y
        moved = False
        for i in range(2, len(nums), 2):
            dx, dy = nums[i], nums[i + 1]
            cx, cy = cx + dx, cy + dy
            if not _check_bounds(cx, cy, in_bounds):
                return _rejected(raw, f"{norm_verb} point {cx},{cy} outside screenshot", index)
            if dx or dy:
                moved = True
            moves.append([dx, dy])
        if not moved:
            return _rejected(raw, f"{norm_verb} must be longer than one pixel", index)
        return Command(norm_verb, {"x": x, "y": y, "moves": moves, **meta}, raw, index)

    if norm_verb == "stroke":
        if len(nums) < 4 or len(nums) % 2 != 0:
            return None if (len(nums) == 0 and prose_ok) else _rejected(raw, "stroke needs X1 Y1 X2 Y2 ...", index)
        pts: list[list[int]] = []
        for i in range(0, len(nums), 2):
            px, py = nums[i], nums[i + 1]
            if not _check_bounds(px, py, in_bounds):
                return _rejected(raw, f"stroke {px},{py} outside screenshot", index)
            pts.append([px, py])
        return Command("stroke", {"pts": pts, **meta}, raw, index)

    if norm_verb == "step":
        if len(nums) >= 3:
            k, x, y = nums[0], nums[1], nums[2]
            if not _check_bounds(x, y, in_bounds):
                return _rejected(raw, f"step {x},{y} outside screenshot", index)
            return Command("step", {"step": k, "x": x, "y": y, **meta}, raw, index)
        return None if prose_ok else _rejected(raw, 'step needs K X Y "label"', index)

    # text / label / card / answer
    args = dict(meta)
    if len(nums) >= 2:
        x, y = nums[0], nums[1]
        if not _check_bounds(x, y, in_bounds):
            return _rejected(raw, f"{norm_verb} {x},{y} outside screenshot", index)
        args["x"], args["y"] = x, y
    if "label" in args and "text" not in args:
        args["text"] = args["label"]
    elif non_num:
        text_tokens = [t for t in core if _parse_int(t) is None]
        if text_tokens:
            args["text"] = " ".join(text_tokens)
    return Command(norm_verb, args, raw, index)


def _format_tail(a: dict[str, Any]) -> str:
    parts: list[str] = []
    if a.get("label"):
        parts.append(_quote(str(a["label"])))
    elif a.get("text") and a.get("x") is not None:
        parts.append(_quote(str(a["text"])))
    if a.get("id"):
        parts.append(f"@{a['id']}")
    if a.get("keep"):
        parts.append("keep")
    return (" " + " ".join(parts)) if parts else ""


def format_line(cmd: Any) -> str:
    v = cmd.verb
    a = cmd.args
    tail = _format_tail(a)
    if v == "circle":
        return f"circle {a['x']} {a['y']} {a['r']}{tail}"
    if v in ("arrow", "line"):
        return f"{v} {a['x1']} {a['y1']} {a['x2']} {a['y2']}{tail}"
    if v in ("highlight", "box", "ellipse"):
        return f"{v} {a['x']} {a['y']} {a['w']} {a['h']}{tail}"
    if v == "erase":
        if "x" in a:
            return f"erase {a['x']} {a['y']} {a['w']} {a['h']}{tail}"
        if "id" in a:
            return f"erase @{a['id']}"
        return "erase"
    if v in ("pen", "marker"):
        mv = " ".join(f"{dx} {dy}" for dx, dy in a["moves"])
        return f"{v} {a['x']} {a['y']} {mv}{tail}"
    if v == "stroke":
        pts = " ".join(f"{px} {py}" for px, py in a["pts"])
        return f"stroke {pts}{tail}"
    if v == "step":
        return f"step {a['step']} {a['x']} {a['y']}{tail}"
    return str(getattr(cmd, "raw", "") or v)


def _grid_to_px(value: int, size: int) -> int:
    v = max(0, min(_GRID - 1, int(value)))
    return max(0, min(size - 1, int(v / _GRID * size)))


def _grid_len_to_px(value: int, size: int) -> int:
    return max(1, round(max(0, min(_GRID, int(value))) / _GRID * size))


def to_frame(cmd: Any, width: int, height: int) -> Any:
    """Convert a draw Command on the 0-1000 grid to exact frame pixels (L101 parity)."""
    if not width or not height:
        return cmd
    v = cmd.verb
    a = dict(getattr(cmd, "args", {}) or {})
    src = getattr(cmd, "source", None) or cmd.raw
    idx = getattr(cmd, "index", 0)

    if v == "circle":
        a["x"] = _grid_to_px(a["x"], width)
        a["y"] = _grid_to_px(a["y"], height)
        a["r"] = _grid_len_to_px(a["r"], round((width + height) / 2))
    elif v in ("arrow", "line"):
        x1, y1 = _grid_to_px(a["x1"], width), _grid_to_px(a["y1"], height)
        x2, y2 = _grid_to_px(a["x2"], width), _grid_to_px(a["y2"], height)
        if (x1, y1) == (x2, y2):
            return _rejected(src, f"{v} needs two different points", idx)
        a["x1"], a["y1"], a["x2"], a["y2"] = x1, y1, x2, y2
    elif v in ("highlight", "box", "ellipse") or (v == "erase" and "x" in a):
        x = _grid_to_px(a["x"], width)
        y = _grid_to_px(a["y"], height)
        w = min(_grid_len_to_px(a["w"], width), max(1, width - x))
        h = min(_grid_len_to_px(a["h"], height), max(1, height - y))
        a["x"], a["y"], a["w"], a["h"] = x, y, w, h
    elif v in ("pen", "marker"):
        gx, gy = int(a["x"]), int(a["y"])
        px, py = _grid_to_px(gx, width), _grid_to_px(gy, height)
        start_x, start_y = px, py
        moves: list[list[int]] = []
        moved = False
        for dx, dy in a["moves"]:
            gx, gy = gx + int(dx), gy + int(dy)
            nx, ny = _grid_to_px(gx, width), _grid_to_px(gy, height)
            ddx, ddy = nx - px, ny - py
            if ddx or ddy:
                moved = True
            moves.append([ddx, ddy])
            px, py = nx, ny
        if not moved:
            return _rejected(src, f"{v} must be longer than one pixel", idx)
        a["x"], a["y"], a["moves"] = start_x, start_y, moves
    elif v == "stroke":
        a["pts"] = [[_grid_to_px(p[0], width), _grid_to_px(p[1], height)] for p in a["pts"]]
    elif "x" in a and "y" in a:
        a["x"] = _grid_to_px(a["x"], width)
        a["y"] = _grid_to_px(a["y"], height)

    out = type(cmd)(verb=v, args=a, raw=cmd.raw, index=idx, source=src)
    out.raw = format_line(out)
    return out


def is_legacy(cmd: Any) -> bool:
    return getattr(cmd, "verb", "") in _LEGACY_VERBS


def feedback_line(kind: str, ids: list[str], by: str) -> str:
    joined = ", ".join(ids) if ids else "all"
    return f"marks {kind} ({joined}) by {by}"


def command_to_operation(
    cmd: Any,
    *,
    made_by: str = "actor:xdive",
    layer_path: str = "/workspace/default",
    target: dict[str, Any] | None = None,
    tools: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Convert a parsed Command (or raw draw line string) into a canonical MarkOperationRecord."""
    if isinstance(cmd, str):
        raw = cmd.strip()
        parts = raw.split(None, 1)
        verb = parts[0] if parts else ""
        rest = parts[1] if len(parts) > 1 else ""

        class _SimpleCmd:
            def __init__(self, verb: str, args: dict[str, Any], raw: str, index: int = 0) -> None:
                self.verb = verb
                self.args = args
                self.raw = raw
                self.index = index

        cmd = parse(verb, verb, rest, raw, 0, None, (None, None), None, _SimpleCmd)

    args = dict(getattr(cmd, "args", {}) or {})
    verb = str(getattr(cmd, "verb", "") or args.get("shape") or "pen").lower()
    # Normalize short grammar keys (r, w, h, x1, y1, pts, moves) for marks_store.legacy_mark_to_operation.
    payload: dict[str, Any] = {**args, "shape": verb}
    if "r" in args and "radius" not in payload:
        payload["radius"] = args["r"]
    if "w" in args and "width" not in payload:
        payload["width"] = args["w"]
    if "h" in args and "height" not in payload:
        payload["height"] = args["h"]
    if "x1" in args and "x" not in payload:
        payload["x"] = args["x1"]
    if "y1" in args and "y" not in payload:
        payload["y"] = args["y1"]
    if "pts" in args and "points" not in payload:
        payload["points"] = args["pts"]
    elif "moves" in args and "points" not in payload:
        cx, cy = args.get("x", 0), args.get("y", 0)
        pts = [[cx, cy]]
        for dx, dy in args["moves"]:
            cx, cy = cx + dx, cy + dy
            pts.append([cx, cy])
        payload["points"] = pts
    if "label" in args and "text" not in payload:
        payload["text"] = args["label"]
    payload["made_by"] = args.get("made_by") or made_by
    payload["layer_path"] = args.get("layer_path") or layer_path
    return legacy_mark_to_operation(payload, target=target or {"address": "screen:primary"}, tools=tools)
