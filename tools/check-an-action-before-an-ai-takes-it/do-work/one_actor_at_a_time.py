"""One actor acts on this computer at a time: an exclusive lock on a file.

A run that moves the pointer or types holds an exclusive lock on one file path. Another run that would act while it is
held is refused at once, with AgentActing; a file that cannot be opened is refused with LockUnavailable. The lock is flock
on macOS and Linux and msvcrt.locking on Windows. Both belong to the open file, so a process that crashes or is killed
lets go at once, and two holders in one process exclude each other like two processes do.

The path and the refusal texts are the caller's: the path is passed to acting(), and the texts default to read-data/
acting-lock.json. Carried from Freefall src/freefall/safety/acting.py (origin/main 9a81e12), behaviour unchanged.
"""

from __future__ import annotations

import json
import os
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

try:
    import fcntl
except ImportError:  # Windows: msvcrt.locking below instead
    fcntl = None
try:
    import msvcrt
except ImportError:  # macOS and Linux: fcntl.flock above
    msvcrt = None

DATA = Path(__file__).resolve().parent.parent / "read-data" / "acting-lock.json"


def _texts() -> dict:
    return json.loads(DATA.read_text(encoding="utf-8"))


class AgentActing(ValueError):
    """Another holder has the lock. A ValueError, so callers get its message."""

    def __init__(self, message: str | None = None):
        super().__init__(_texts()["busy"] if message is None else message)


class LockUnavailable(AgentActing):
    """The lock file cannot be created or opened: the run refuses, since it could not tell whether another one acts."""

    def __init__(self, exc: OSError, template: str | None = None):
        why = exc.strerror or type(exc).__name__
        text = _texts()["unavailable"] if template is None else template
        super().__init__(text.format(why=why))


def _try_lock(fd: int) -> bool:
    if fcntl is not None:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        return True
    if msvcrt is not None:
        os.lseek(fd, 0, os.SEEK_SET)
        try:
            msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
        except OSError:
            return False
        return True
    return True  # no lock call on this system


@contextmanager
def acting(path: Path, busy: str | None = None, unavailable: str | None = None) -> Iterator[None]:
    """Hold the lock at `path` for the block; AgentActing at once if another holder has it, LockUnavailable if the
    file cannot be opened. `busy` and `unavailable` override the texts of read-data/acting-lock.json."""
    try:
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
    except OSError as exc:
        raise LockUnavailable(exc, unavailable) from None
    try:
        if not _try_lock(fd):
            raise AgentActing(busy)
        try:
            yield
        finally:
            if fcntl is None and msvcrt is not None:
                os.lseek(fd, 0, os.SEEK_SET)
                msvcrt.locking(fd, msvcrt.LK_UNLCK, 1)
    finally:
        os.close(fd)  # closing releases a flock
