"""One-time, idempotent data folder migration from legacy Freefall paths to xdive paths (V58)."""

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
    """Migrate legacy ~/.freefall, Application Support/Freefall, and Logs/Freefall to xdive equivalents."""
    base = home or Path.home()
    moved = {
        "data": migrate_folder(base / ".freefall", base / ".xdive", mode=0o700),
    }
    if sys.platform == "darwin":
        moved["support"] = migrate_folder(
            base / "Library/Application Support/Freefall",
            base / "Library/Application Support/xdive",
            mode=0o700,
        )
        moved["logs"] = migrate_folder(
            base / "Library/Logs/Freefall",
            base / "Library/Logs/xdive",
            mode=0o700,
        )
    return moved
