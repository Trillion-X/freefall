"""Thin glue exposing canonical routine catalog/match/replay from tools/run-work-later-or-on-a-repeat."""

from __future__ import annotations

import sys

from ..tasks import routines as _routines

sys.modules[__name__] = _routines
