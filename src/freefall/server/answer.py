"""Fast first words: one more AI answers the person's line out loud at once, while the AI it went to works.

`answer_routes` (config, FREEFALL_ANSWER_ROUTES) is a file of model route rows of the shape tool:route-model-calls
keeps (src/model-routes.json); its `answer-a-persons-message` row names the model that writes the first spoken
sentence (`answerer`, an OpenAI-shaped chat server on this Mac). Freefall names no model: changing the row changes it.

This AI never stands in for another: the line still goes to the AI it is for (hearing.py, the wake, the planner) at
the same moment, and that AI's real answer comes in its own time. The answer is spoken sentence by sentence as it
streams, under this AI's own name. Each stage is timed in ms from the moment the words were known, and logged (never
the words). Jibran, Dec 16 2026 11:30 PM CST: one local model in place of his AIs downgrades Freefall.
"""

from __future__ import annotations

import asyncio
import json
import re
import time
from pathlib import Path

import httpx

ROW = "answer-a-persons-message"
SENTENCE_END = re.compile(r"(?<=[.!?…])\s")


def read_row(path: str) -> dict | None:
    """The answer row of the routes file at `path`, or None when none is set or it holds none."""
    if not path:
        return None
    try:
        row = json.loads(Path(path).expanduser().read_text(encoding="utf-8")).get(ROW)
    except (OSError, ValueError, AttributeError):
        return None
    if not isinstance(row, dict) or not isinstance(row.get("answerer"), dict):
        return None
    return row


async def route(row: dict, text: str) -> str | None:
    """The router's choice for `text` (an option of the row), or None when it has no router or does not answer.
    Measured only: nothing waits for it (the line reached its agent before this runs)."""
    r = row.get("router")
    if not isinstance(r, dict) or not r.get("url"):
        return None
    body = {
        "state": {"the_person_said": text},
        "questions": {"route": {"question": r["question"], "options": r["options"]}},
    }
    try:
        async with httpx.AsyncClient(timeout=r.get("wait_ms", 1500) / 1000) as client:
            got = await client.post(r["url"], json=body)
        return got.json()["answers"]["route"]["choice"]
    except (httpx.HTTPError, ValueError, KeyError, TypeError):
        return None


async def sentences(row: dict, text: str, name: str):
    """The answerer's reply, yielded one sentence at a time as it streams."""
    a = row["answerer"]
    body = {
        "model": a["model"],
        "stream": True,
        "max_tokens": a.get("max_tokens", 60),
        "messages": [{"role": "system", "content": a["system"].format(name=name)}, {"role": "user", "content": text}],
        **a.get("extra_body", {}),
    }
    held = ""
    async with httpx.AsyncClient(timeout=a.get("wait_ms", 3000) / 1000) as client:
        async with client.stream("POST", a["url"], json=body) as r:
            r.raise_for_status()
            async for line in r.aiter_lines():
                if not line.startswith("data:") or line.strip() == "data: [DONE]":
                    continue
                try:
                    held += json.loads(line[5:])["choices"][0]["delta"].get("content") or ""
                except (ValueError, KeyError, IndexError, TypeError):
                    continue
                *done, held = SENTENCE_END.split(held)
                for s in done:
                    if s.strip():
                        yield s.strip()
    if held.strip():
        yield held.strip()


async def answer(row: dict, text: str, name: str, speak, log) -> None:
    """Answer `text` as `name`, speaking each sentence with `speak(sentence)`; logs each stage's ms."""
    t0 = time.perf_counter()
    ms = lambda: round((time.perf_counter() - t0) * 1000)  # noqa: E731
    routed = asyncio.create_task(route(row, text))  # measured beside the answer, never awaited before it
    first = True
    try:
        async for sentence in sentences(row, text, name):
            if first:
                log(f"answer: first sentence ready at {ms()} ms")
                first = False
            speak(sentence)
    except (httpx.HTTPError, KeyError, TypeError) as exc:
        log(f"answer: the answerer did not answer ({type(exc).__name__}) at {ms()} ms")
    choice = await routed
    log(f"answer: routed {choice!r} at {ms()} ms")
