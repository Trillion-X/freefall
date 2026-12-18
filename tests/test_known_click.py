"""A click on a label the screen shows once is answered without a model (V12-3)."""

from types import SimpleNamespace

from freefall.server.known_click import known_element


def table(*elements):
    return SimpleNamespace(elements={n: el for n, el in enumerate(elements, start=1)})


def button(title, **extra):
    return dict(role="AXButton", title=title, x=10, y=10, w=80, h=24, **extra)


def test_one_match_clicks_its_number():
    assert known_element('click "Apply"', table(button("Cancel"), button("Apply"))) == 2


def test_label_match_ignores_case_and_spacing():
    assert known_element("press the  apply   button", table(button("Apply"))) == 1


def test_two_matches_do_not_guess():
    assert known_element('click "Apply"', table(button("Apply"), button("Apply"))) is None


def test_disabled_element_is_skipped():
    assert known_element('click "Apply"', table(button("Apply", enabled=False))) is None


def test_typing_is_not_a_click():
    assert known_element("type hello", table(button("hello"))) is None


def test_element_reference_is_not_a_label():
    assert known_element("press #2", table(button("Apply"))) is None


def test_no_table_is_none():
    assert known_element('click "Apply"', None) is None


def test_a_shown_label_is_clicked_by_number_with_no_planner(monkeypatch):
    """End to end: a spoken or typed click on a label the screen shows once posts `click #N` through the
    gate, and no planner provider is ever asked for a line."""
    import asyncio

    from test_elements import RESULT, SEARCH, client, payload
    from test_instant import ack, send, until

    def no_planner(*args, **kwargs):
        raise AssertionError("a planner was called for a label the screen shows once")

    monkeypatch.setattr("freefall.server.session.get_provider", no_planner)

    async def run():
        async with client(mode="background") as (ws, s):
            await send(ws, "ax.elements", **payload(SEARCH, RESULT))
            await asyncio.sleep(0.05)
            await send(ws, "input.text.append", text='click "Search"')
            started = await until(ws, "computer.safety.started")
            finished = await until(ws, "computer.safety.finished", cmd_id=started["cmd_id"])
            assert finished["outcome"] == "allow"
            c = (await until(ws, "computer.commands"))["cmds"][0]
            assert c["line"] == "press #2"  # click #N on an AXButton is the element press (parse_line)
            await ack(ws, c)
            await asyncio.wait_for(s.job, 1)

    asyncio.run(run())
