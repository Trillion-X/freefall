"""The router is measured beside the answer and never gates it or the wake (V5.1)."""

import asyncio

from freefall.server import answer


def test_the_router_choice_is_logged_beside_the_answer(monkeypatch):
    async def sentences(row, text, name):
        yield "Yes, I hear you."

    async def route(row, text):
        return "real work"

    monkeypatch.setattr(answer, "sentences", sentences)
    monkeypatch.setattr(answer, "route", route)
    said, logged = [], []
    row = {"answerer": {"model": "m", "url": "http://127.0.0.1:1/a", "system": "You are {name}."}}
    asyncio.run(answer.answer(row, "Clive, can you hear me", "Freefall", said.append, logged.append))
    assert said == []  # real work speaks nothing (R147, V1b): only an answer-now choice is spoken
    assert any(x.startswith("answer: routed 'real work'") for x in logged)


def test_a_row_without_a_router_routes_to_none():
    assert asyncio.run(answer.route({"answerer": {"model": "m"}}, "hi")) is None
