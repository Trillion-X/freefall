"""Idempotent data folder migration helper for xdive."""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path


def migrate_folder(old: Path, new: Path, *, mode: int | None = None) -> bool:
    """Move `old` to `new` once when `old` exists and `new` does not.

    Returns True when a migration happened, False otherwise. Never overwrites an existing `new` folder.
    """
    if new.exists() or not old.exists():
        return False
    new.parent.mkdir(parents=True, exist_ok=True)
    try:
        old.rename(new)
    except OSError:
        shutil.copytree(old, new, symlinks=True)
    if mode is not None and sys.platform != "win32":
        try:
            os.chmod(new, mode)
        except OSError:
            pass
    return True


def migrate_home_dirs(home: Path | None = None) -> dict[str, bool]:
    """Ensure xdive home data directories exist cleanly."""
    base = home or Path.home()
    data_dir = base / ".xdive"
    if not data_dir.exists():
        data_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    moved = {"data": False}
    if sys.platform == "darwin":
        moved["support"] = False
        moved["logs"] = False
    return moved
