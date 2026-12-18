"""The Neural Engine hearing server, started and kept up by the brain (V36).

The hearing row's `neural-engine` entry names a local server (`url`) and how to start it (`serve`: the binary's path
under the copied tools, and its arguments). The binary is built into the app at staging (scripts/dmg_brain.py
build_neural_engine), so nothing depends on a scratch path or a process someone started by hand.

`ensure()` is called before every request: when the port answers it returns at once; when it does not, the brain
starts the binary (its own child, owned here, stopped with the brain) and waits until the port answers. A child that
exited is started again on the next request. A server that cannot start raises HearingError and the hearing route
goes to the next row in order.
"""

from __future__ import annotations

import asyncio
import atexit
import signal
from pathlib import Path
from urllib.parse import urlsplit

from ..tools_root import root as tools_root

START_WAIT_S = 20.0
SETTLE_S = 1.5  # a child that cannot bind the port exits within this time; a listener seen before then is not ours
PROBE_S = 0.3

_children: list[asyncio.subprocess.Process] = []


def _stop_children() -> None:
    for proc in _children:
        if proc.returncode is None:
            try:
                proc.send_signal(signal.SIGTERM)
            except ProcessLookupError:
                pass


atexit.register(_stop_children)


def binary_path(serve: dict) -> Path:
    """The server binary the row names, under the copied tools folder (the app's or the checkout's)."""
    return tools_root() / serve["binary"]


async def _listening(host: str, port: int) -> bool:
    try:
        _, writer = await asyncio.wait_for(asyncio.open_connection(host, port), PROBE_S)
    except (OSError, asyncio.TimeoutError):
        return False
    writer.close()
    await writer.wait_closed()
    return True


class Server:
    """One hearing server the brain keeps running for one hearing row entry."""

    def __init__(self, url: str, serve: dict):
        parts = urlsplit(url)
        self.host = parts.hostname or "127.0.0.1"
        self.port = parts.port or 80
        self.serve = serve
        self.proc: asyncio.subprocess.Process | None = None
        self._lock = asyncio.Lock()

    async def ensure(self) -> None:
        from .hearing_row import HearingError  # the row's error type, from the module that reads the row

        """Return when OUR child server is up: alive, and listening on the port for at least SETTLE_S. A listener that
        is not our child (another process on the port) never counts: a child that cannot bind exits, and that is an
        error, not a success."""
        async with self._lock:
            loop = asyncio.get_running_loop()
            if self.proc is not None and self.proc.returncode is None and await _listening(self.host, self.port):
                return
            binary = binary_path(self.serve)
            if self.proc is None or self.proc.returncode is not None:
                if not binary.is_file():
                    raise HearingError(f"the neural-engine server binary is not in the app: {binary}")
                args = [str(binary), *[str(a) for a in self.serve.get("args", [])]]
                self.proc = await asyncio.create_subprocess_exec(*args, stdout=asyncio.subprocess.DEVNULL, stderr=None)
                _children.append(self.proc)
                started = loop.time()
            deadline = loop.time() + START_WAIT_S
            up_since = None
            while loop.time() < deadline:
                if self.proc.returncode is not None:
                    raise HearingError(
                        f"the neural-engine server exited at start (code {self.proc.returncode}); "
                        f"{self.host}:{self.port} may be taken by another process"
                    )
                if await _listening(self.host, self.port) and loop.time() - started >= SETTLE_S:
                    up_since = up_since or loop.time()
                    if loop.time() - up_since >= 0.5:
                        return
                else:
                    up_since = None
                await asyncio.sleep(0.2)
            raise HearingError(f"the neural-engine server did not listen on {self.host}:{self.port} within {START_WAIT_S:.0f} s")
