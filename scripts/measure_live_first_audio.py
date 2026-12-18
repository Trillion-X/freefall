"""Measure time to first audio from Gemini Live, per model, on the same prompts.

Uses the real live backend (freefall.live.make_backend -> live/gemini.py ->
providers/gemini_live.py). For each timed prompt: open a session (not timed),
send the prompt as realtime text, and time from the send to the first
`audio_out` event. The API key is read by Freefall's own Config.api_key from
the environment (GEMINI_API_KEY), which the caller sets from the vault; this
script never prints or stores it.

Usage (from the repo root, key supplied by the caller from the vault):
  GEMINI_API_KEY="$(sh <trillion-apps>/scripts/read-a-held-value.sh read gemini-api-key)" \
    /opt/homebrew/bin/python3.13 scripts/measure_live_first_audio.py [--rounds 2] [--json-out PATH]

Order: for each round and prompt, the two models run in alternating order
(model order flips with prompt index plus round), so neither always goes first.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import statistics
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))

from freefall.config import Config  # noqa: E402
from freefall.live import make_backend  # noqa: E402

MODELS = ("gemini-live:gemini-live-1", "gemini-live:gemini-4-live")

PROMPTS = (
    "Say the word hello.",
    "What is two plus two?",
    "Name one primary colour.",
    "Count from one to three.",
    "Say good morning.",
)

SYSTEM = "You are a voice assistant. Answer in one short sentence."
TIMEOUT_S = 60.0


async def time_one(spec: str, prompt: str, config: Config) -> dict:
    row: dict = {"model": spec, "prompt": prompt, "first_audio_ms": None, "connect_ms": None, "error": None}
    backend = make_backend(spec, config)
    try:
        t_conn = time.perf_counter()
        await backend.connect(SYSTEM, ())
        row["connect_ms"] = round((time.perf_counter() - t_conn) * 1000, 1)

        async def wait_for_audio() -> None:
            t0 = time.perf_counter()
            await backend.send_text(prompt)
            async for ev in backend.events():
                if ev.kind == "audio_out" and ev.audio:
                    row["first_audio_ms"] = round((time.perf_counter() - t0) * 1000, 1)
                    return
                if ev.kind in ("error", "closed"):
                    row["error"] = ev.kind + (": " + ev.text if ev.text else "")
                    return

        await asyncio.wait_for(wait_for_audio(), TIMEOUT_S)
    except asyncio.TimeoutError:
        row["error"] = f"no audio within {TIMEOUT_S:.0f} s"
    except Exception as exc:  # record the failure, keep measuring
        row["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        try:
            await backend.close()
        except Exception:
            pass
    return row


def order_for(prompt_index: int, round_index: int) -> tuple[str, str]:
    a, b = MODELS
    return (a, b) if (prompt_index + round_index) % 2 == 0 else (b, a)


async def main_async(rounds: int) -> list[dict]:
    config = Config()
    rows: list[dict] = []
    for r in range(rounds):
        for i, prompt in enumerate(PROMPTS):
            for spec in order_for(i, r):
                row = await time_one(spec, prompt, config)
                row["round"] = r + 1
                row["prompt_index"] = i + 1
                rows.append(row)
                print(
                    f"round {r + 1} prompt {i + 1} {spec:<28} first_audio_ms={row['first_audio_ms']} "
                    f"connect_ms={row['connect_ms']} error={row['error']}",
                    flush=True,
                )
    return rows


def summarize(rows: list[dict]) -> dict:
    out = {}
    for spec in MODELS:
        vals = [r["first_audio_ms"] for r in rows if r["model"] == spec and r["first_audio_ms"] is not None]
        errs = [r for r in rows if r["model"] == spec and r["error"]]
        out[spec] = {
            "n_timed": len(vals),
            "median_ms": round(statistics.median(vals), 1) if vals else None,
            "max_ms": round(max(vals), 1) if vals else None,
            "errors": len(errs),
        }
    meds = [out[m]["median_ms"] for m in MODELS]
    if all(m is not None for m in meds):
        lo, hi = min(meds), max(meds)
        out["median_gap_pct"] = round((hi - lo) / hi * 100, 1)
        out["faster"] = MODELS[0] if meds[0] <= meds[1] else MODELS[1]
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rounds", type=int, default=2)
    ap.add_argument("--json-out", type=str, default="")
    args = ap.parse_args()
    if not os.environ.get("GEMINI_API_KEY") and not os.environ.get("GOOGLE_API_KEY"):
        print("no Gemini key in the environment (set from the vault, see module doc)", file=sys.stderr)
        return 2
    rows = asyncio.run(main_async(args.rounds))
    summary = summarize(rows)
    print(json.dumps({"summary": summary, "rows": rows}, indent=1))
    if args.json_out:
        Path(args.json_out).write_text(json.dumps({"summary": summary, "rows": rows}, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
