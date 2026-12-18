"""Where the copied tools are, from one place. In a checkout it is the repo's tools/ folder. In the app it is
Contents/Resources/brain/tools, which the build fills from src/freefall/brain_tools.json (scripts/dmg_brain.py stage_tools).
The brain's interpreter lives at Resources/brain/python, so its parent holds tools/."""

from __future__ import annotations

import sys
from pathlib import Path


def root() -> Path:
    repo = Path(__file__).resolve().parents[2] / "tools"
    return repo if repo.is_dir() else Path(sys.prefix).parent / "tools"
