"""A click on a label the screen already shows, with no model (V12-3).

The rule is the first tier of a computer-use escalation ladder from the computer-use survey: one
accessibility element whose text is the label, and nothing else matches. It is restated here in
plain local element matching; no code is copied. Returns the element number only when exactly one enabled
element carries that text, so an ambiguous label goes to the model instead of being guessed.
"""

import re

from .. import _runtime
TEXT_KEYS = _runtime.load_sibling_file('elements', 'read-what-is-on-screen', 'do-work/elements.py').TEXT_KEYS

_CLICK = re.compile(
    r'^\s*(click|press|tap)\s+(?:the\s+)?(?P<q>["“])?(?P<label>.+?)(?(q)["”"])\s*(?:button)?\s*$',
    re.I,
)


def _norm(s: str) -> str:
    return " ".join(s.split()).casefold()


def known_element(text: str, table) -> int | None:
    if table is None:
        return None
    m = _CLICK.match(text)
    if not m:
        return None
    want = _norm(m.group("label"))
    hits = []
    for n, el in table.elements.items():
        if el.get("enabled") is False:
            continue
        for k in TEXT_KEYS:
            v = el.get(k)
            if isinstance(v, str) and _norm(v) == want:
                hits.append(n)
                break
    return hits[0] if len(hits) == 1 else None
