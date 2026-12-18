"""The person's words are answered at once, by the model their route row names.

`answer_routes` (config, FREEFALL_ANSWER_ROUTES) is a file of model route rows of the shape tool:route-model-calls
keeps (src/model-routes.json); its `answer-a-persons-message` row says which model routes a line (`router`: answer
now, or real work for a big agent) and which model writes the first spoken sentence (`answerer`, an OpenAI-shaped
chat server on this Mac). Freefall names no model: changing the row changes the model.

The router and the answerer are asked at the same moment; the answer is spoken sentence by sentence once the router
says it is an answer now, so the first sentence is heard while the rest is still being written. Real work is also handed to the agent the
person talks to (hearing.py), which answers in its own time. Every stage is timed in ms from the moment the words
were known, and logged (never the words).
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
    """The router's choice for `text` (an option of the row), or None when it has no router or does not answer."""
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


async def answer(row: dict, text: str, name: str, speak, log, timing=None) -> str | None:
    """Route and answer `text`. The router and the answerer are asked at the same moment; the answerer's first
    sentence is written while the router decides. Only an answer-now choice is spoken, sentence by sentence (the
    first sound is the real answer, R147). Real work, a router that did not answer, or an answerer that failed
    speaks nothing: the agent the person talks to speaks its own real events. Returns the router's choice.
    Logs each stage's ms from the moment the words were known. `timing(first_sentence_ready_ms=, routed_ms=,
    routed=)` gets the same numbers as data (None where a stage did not finish), for the first-response rows."""
    t0 = time.perf_counter()
    ms = lambda: round((time.perf_counter() - t0) * 1000)  # noqa: E731
    answers_now = (row.get("router") or {}).get("answers_now_when")
    routed = asyncio.create_task(route(row, text))
    stream = sentences(row, text, name)
    choice = None
    first_ms = None
    routed_ms = None
    try:
        first = await anext(stream, None)
        if first is not None:
            first_ms = ms()
        choice = await routed
        routed_ms = ms()
        log(f"answer: routed {choice!r} at {routed_ms} ms")
        if choice == answers_now and first is not None:
            log(f"answer: first sentence ready at {first_ms} ms")
            speak(first)
            async for sentence in stream:
                speak(sentence)
    except (httpx.HTTPError, KeyError, TypeError) as exc:
        log(f"answer: the answerer did not answer ({type(exc).__name__}) at {ms()} ms")
    finally:
        routed.cancel()  # a no-op once the router has answered
        await stream.aclose()
    if timing is not None:
        timing(first_sentence_ready_ms=first_ms, routed_ms=routed_ms, routed=choice)
    return choice
