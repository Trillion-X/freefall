"""His hands win. An act line waits out a person's mouse or key input, then refuses.

Windows: 1.5 s busy after a human key, click or scroll (computer-use survey, hands-lease rule; brain/loop.py:2276).
Poll: 50 ms (the same survey rule re-reads the focus every 50 ms).
Freshness: the client reports `human_idle_s` in client.state. A report is a snapshot, so the client must
send a new one while the person is typing or moving the mouse; a stale report would make the wait below
end early. Until the Mac client reports the field, human_idle_s() is None and hands_free() returns True.
"""

import asyncio

from .. import _runtime

def _cursor_rows():
    return _runtime.get('cursor_rows') or _runtime.load_sibling_file('cursor_rows', 'share-cursors-between-people-and-computers', 'do-work/rows.py')

BUSY_S = 1.5
WAIT_POLL_S = 0.05


def human_idle_s(state: dict) -> float | None:
    """Seconds since the person last pressed a key or moved the mouse, as the client reported it
    in client.state field `human_idle_s`; None when the client did not report it."""
    v = state.get("human_idle_s")
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v < 0:
        return None
    return float(v)


async def hands_free(session) -> bool:
    """True when the person has been idle BUSY_S, now or within BUSY_S of waiting.
    False after the wait: the act line must not post. Writes one `pointer.taken` event per refusal.
    A live person's cursor holding an AI cursor (a grab, cursors/fingers.py) is the person's hand on
    the pointer: the act line refuses at once and says so."""
    if _cursor_rows().person_holds_ai_at():
        await session.emit("pointer.taken", holder="person-cursor")
        return False
    idle = human_idle_s(session.state)
    if idle is None or idle >= BUSY_S:
        return True
    await session.emit("pointer.taken", idle_s=round(idle, 3))
    deadline = session.clock.now() + BUSY_S
    while session.clock.now() < deadline:
        await asyncio.sleep(WAIT_POLL_S)
        idle = human_idle_s(session.state)
        if idle is None or idle >= BUSY_S:
            return True
    return False
