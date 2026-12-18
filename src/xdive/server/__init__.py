"""WebSocket sessions and an owner-only local control channel.

POSIX uses a unix socket in ~/.xdive (0700). Windows has no asyncio unix
server, so there the control channel is a loopback TCP port; its port and a
random per-run token go to ~/.xdive/control-<port>.json, protected by the
user profile's ACLs, and every request must carry that token.
"""

import asyncio
import functools
import hashlib
import hmac
import itertools
import json
import logging
import os
import secrets
import struct
import sys
import tempfile
from contextlib import suppress
from pathlib import Path

from websockets.asyncio.server import serve as listen
from websockets.exceptions import ConnectionClosed, InvalidMessage, InvalidUpgrade

from .dispatch import DryRunOnly, MissingKey
from . import flow_dispatch, placed_items, wake
from .hearing import Hearing, clean_name, listener_id
from .seats import from_config as seats_from_config
from .seats import greet as seats_greet
from ..redact import redact
from .session import PLANNER_NAME, Session, log

NOT_RUNNING = "Freefall is not open: open the Freefall app, then talk with push to talk"


def socket_path(port):
    from ..migrate import migrate_home_dirs
    migrate_home_dirs()
    directory = Path.home() / ".xdive"
    if sys.platform == "win32":
        directory.mkdir(parents=True, exist_ok=True)
        return directory / f"control-{port}.json"
    directory.mkdir(mode=0o700, exist_ok=True)
    info = directory.stat()
    if info.st_uid == os.getuid() and info.st_mode & 0o077 and not info.st_mode & 0o022:
        # Made earlier under the default umask: others could read it but never
        # write to it, so nothing can have been planted and tightening is safe.
        directory.chmod(0o700)
        info = directory.stat()
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise PermissionError("~/.xdive must be private (0700)")
    return directory / f"control-{port}.sock"


# The app that starts this brain puts a fresh random token here (public
# #958). Read once and removed from the environment, so programs the brain
# starts never inherit it; never logged, never written anywhere.
OWNER_TOKEN_ENV = "FREEFALL_OWNER_TOKEN"

# The token itself never crosses the socket. The app sends a fresh nonce and
# HMAC(token, APP_ROLE + nonce); the brain answers HMAC(token, BRAIN_ROLE +
# nonce) in session.created. Each side proves it holds the token, and the
# two labels keep one side's proof from being replayed as the other's.
OWNER_APP_ROLE = b"xdive owner app\n"
OWNER_BRAIN_ROLE = b"xdive owner brain\n"


def take_owner_token() -> str | None:
    token = os.environ.pop(OWNER_TOKEN_ENV, None)
    return token if token and len(token) >= 32 else None


def owner_proof(token: str, role: bytes, nonce: str) -> str:
    return hmac.new(token.encode(), role + nonce.encode(), hashlib.sha256).hexdigest()


def _valid_nonce(nonce) -> bool:
    return isinstance(nonce, str) and 32 <= len(nonce) <= 128 and nonce.isascii() and nonce.isalnum()


# Task ids stay numeric and fit a JSON safe integer, but each brain process
# starts in its own block: a random 35-bit prefix times the block size. A
# reconnect keeps counting from the same Hub, while an id from before a brain
# restart never names a newer task (public #1159). Hubs in one process get
# successive blocks so their ids cannot collide either.
_TASK_ID_BLOCK = 100_000
_TASK_ID_PREFIX_BITS = 35  # max id ~3.4e15, below 2**53
_PROCESS_TASK_BASE = secrets.randbelow(1 << _TASK_ID_PREFIX_BITS) * _TASK_ID_BLOCK
_HUB_TASK_BLOCKS = itertools.count()


def _task_id_start() -> int:
    # +1: never 0, even when the random prefix is 0 (code reads a task id 0 as no task).
    return _PROCESS_TASK_BASE + next(_HUB_TASK_BLOCKS) * _TASK_ID_BLOCK + 1


class Hub:
    def __init__(self, cfg, owner_token=None):
        self.cfg = cfg
        self.sessions = set()
        # A session that proves this token in session.create is the app that
        # started the brain: it may set the user's settings (Drive,
        # confirmations, the Live provider). A brain started with a token
        # serves that app only; a brain started by hand (no token) serves any
        # local client, and those can only make settings stricter.
        self._owner_token = owner_token
        # Task ids for every session of this brain: a reconnect starts a new
        # session but never reuses an id, so an MCP client polling an id from
        # before it gets "unknown task", not a newer task (public #1039). The
        # starting block is per process, so a task id from before a brain
        # restart cannot name a task of the new process either (public #1159).
        self.task_ids = functools.partial(next, itertools.count(_task_id_start()))
        self._nonces = set()  # owner nonces already used: a proof is good once
        # The MCP clients listening for what the user says (hearing.py),
        # shared by every session: a reconnecting app keeps its listeners.
        voice_base = self.cfg.base_urls.get("voice-local", "") if self.cfg is not None else ""
        self.hearing = Hearing(seats=seats_from_config(voice_base))
        if self.hearing.seats is not None:
            self.hearing.on_new_seat = lambda seat, listener: seats_greet(voice_base, seat["name"], seat["voice"])
        self.actors: list[dict] = []  # the actor rows last given to set_actors
        self.fan_rows: list[dict] = []  # the same rows with their routes, for the fan-out (V23, V32)
        self.placed_items: list[dict] = []  # canonical screen-layer placed items (put-item.mjs)
        self._active_wakes: set[str] = set()  # listener client ids currently running a wake turn
        self.hearing.on_change = self.agents_changed
        self.hearing.on_unanswered = self.wake_chat
        self.hearing.can_wake = lambda listener: wake.command(listener.where) is not None
        self._telling: set[asyncio.Task] = set()
        self._control_tasks: set[asyncio.Task] = set()  # control requests in flight

    async def refresh_actors_forever(self) -> None:
        """Every refresh_seconds, read the actor rows (freefall/actors.py, the one data function) and give them to
        set_actors, so the apps' panels show the rows as they are now. A failed read is named and tried again."""
        from ..actors import load_settings, read_brain_rows, shape_rows

        settings = load_settings()
        while True:
            try:
                rows = await asyncio.to_thread(read_brain_rows, settings, seat_of=self.seat_of_session)
                self.fan_rows = rows
                self.set_actors(shape_rows(rows))
            except (RuntimeError, OSError, ValueError) as exc:
                print(f"actors: the actor rows could not be read: {exc}", file=sys.stderr, flush=True)
            await asyncio.sleep(settings["refresh_seconds"])

    def seat_of_session(self, session_id):
        """The seat's {name, voice} for an AI session id, or None (no seat yet for it)."""
        seats = self.hearing.seats
        return seats.seats.get("session:" + session_id) if seats is not None else None

    def set_actors(self, actors: list[dict]) -> None:
        """The actor rows as they are now (id, name, voice, working_on, speaking): kept for the apps that
        connect later and told to every app session when they differ from what was last told (actors.updated)."""
        if actors == self.actors:
            return
        self.actors = actors
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return
        for s in list(self.sessions):
            task = loop.create_task(self._tell_actors(s, actors))
            self._telling.add(task)
            task.add_done_callback(self._telling.discard)

    @staticmethod
    async def _tell_actors(s, actors: list[dict]) -> None:
        with suppress(ConnectionClosed):
            await s.emit("actors.updated", actors=actors)

    def set_placed_items(self, items: list[dict]) -> None:
        """Broadcast canonical screen-layer placed items (put-item.mjs) to every connected app session."""
        self.placed_items = list(items)
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return
        for s in list(self.sessions):
            task = loop.create_task(self._tell_placed(s, self.placed_items))
            self._telling.add(task)
            task.add_done_callback(self._telling.discard)

    @staticmethod
    async def _tell_placed(s, items: list[dict]) -> None:
        with suppress(ConnectionClosed):
            await s.emit("placed.updated", items=items)

    def open_session_rows(self) -> list[dict]:
        """Current live listeners shaped for canonical harness/dispatch-or-spawn.mjs."""
        rows = []
        for l in self.hearing.listeners.values():
            if not (l.present > 0 or l.waiting or wake.command(l.where) is not None):
                continue
            busy = l.client in self._active_wakes or wake.is_busy(l.client)
            rows.append({
                "session_id": l.client,
                "actor": l.name or l.kind or l.client,
                "state": "busy" if busy else "ready",
                "space": "screen",
            })
        return rows

    def agents_changed(self, agents: list[dict]) -> None:
        """Tell every app session which agents are there (agents.updated)."""
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return  # no app is connected outside the brain's loop
        for s in list(self.sessions):
            task = loop.create_task(self._tell_agents(s, agents))
            self._telling.add(task)  # kept until sent: a dropped task could be collected mid-send
            task.add_done_callback(self._telling.discard)

    def wake_chat(self, listener, heard: dict) -> bool:
        """The person spoke to an agent that is not inside freefall_listen: consult canonical
        harness/dispatch-or-spawn.mjs to wake an idle chat or auto-spawn a parallel thread when busy."""
        argv = wake.command(listener.where)
        if argv is None:
            return False
        name = listener.name or listener.kind or "you"
        try:
            task = asyncio.get_running_loop().create_task(self._wake_or_spawn(listener, argv, heard, name))
        except RuntimeError:
            return False
        self._telling.add(task)
        task.add_done_callback(self._telling.discard)
        return True

    async def _wake_or_spawn(self, listener, argv, heard: dict, name: str) -> None:
        # Ask canonical registry dispatch-or-spawn when this listener is already busy in a turn.
        listener_busy = listener.client in self._active_wakes or wake.is_busy(listener.client)
        if listener_busy:
            try:
                plan = await asyncio.to_thread(
                    flow_dispatch.decide_dispatch,
                    {"by": "person", "modality": "voice", "text": heard.get("text", "")},
                    self.open_session_rows(),
                )
            except Exception:
                plan = None
            actions = (plan or {}).get("actions") or []
            if actions and actions[0].get("decision") == "spawn":
                spawn_argv = wake.spawn_command(title=heard.get("text", "Voice task")[:60])
                if spawn_argv is not None:
                    actor = actions[0].get("actor") or "worker"
                    words = await asyncio.to_thread(wake.message, heard, actor)
                    tid, err = await wake.spawn(spawn_argv, words)
                    if err is None:
                        log(f"push to talk: auto-spawned parallel thread {tid or actor} while {redact(name)} was busy")
                        return
                    log(f"push to talk: parallel spawn failed ({err}); queuing on {redact(name)}")
        await self._wake_chat(listener, argv, heard, name)

    async def _wake_chat(self, listener, argv, heard: dict, name: str) -> None:
        self._active_wakes.add(listener.client)
        try:
            words = await asyncio.to_thread(wake.message, heard, name)
            failed = await wake.run(argv, words, listener.client)
            if failed is not None:
                log(f"push to talk: could not wake {redact(name)}'s chat ({failed}): kept for its next listen")
                listener.heard.append(heard)
                listener.wake.set()
                return
            log(f"push to talk: woke {redact(name)}'s chat")
        finally:
            self._active_wakes.discard(listener.client)

    async def handle_trigger(self, req: dict, default_by: str) -> dict:
        """Modality-agnostic trigger op backed by canonical harness/dispatch-or-spawn.mjs."""
        dry_run = bool(req.get("dry_run"))
        project = req.get("project")
        trigger = {
            "by": req.get("by") or "person",
            "made_by": req.get("made_by") or default_by,
            "modality": req.get("modality") or "voice",
            "text": req.get("text") or "",
            "space": req.get("space"),
            "work_key": req.get("work_key"),
            "target_actors": req.get("target_actors"),
            "force_spawn": bool(req.get("force_spawn")),
            "intents": req.get("intents"),
            "payload": req.get("payload"),
        }
        options = {"modalities": req["modalities"]} if isinstance(req.get("modalities"), dict) else None
        plan = await asyncio.to_thread(flow_dispatch.decide_dispatch, trigger, self.open_session_rows(), options)
        if not plan.get("ok"):
            raise ValueError(plan.get("refused") or "trigger refused")
        woken: list[dict] = []
        spawned: list[dict] = []
        if not dry_run:
            now_iso = self.hearing.now().isoformat(timespec="seconds")
            for act in plan.get("actions", []):
                intent = act.get("intent") or {}
                text = str(intent.get("text") or trigger.get("text") or "").strip()
                if not text and intent.get("payload") is not None:
                    text = json.dumps(intent["payload"])
                if not text:
                    text = f"Triggered via {act.get('modality')}"
                heard = {"text": text, "heard_at": now_iso, "addressed": None, "to": act.get("actor") or "worker"}
                if act.get("decision") == "wake" and act.get("session_id") in self.hearing.listeners:
                    target = self.hearing.listeners[act["session_id"]]
                    argv = wake.command(target.where)
                    if argv is not None:
                        task = asyncio.get_running_loop().create_task(self._wake_chat(target, argv, heard, act.get("actor") or "you"))
                        self._telling.add(task)
                        task.add_done_callback(self._telling.discard)
                        woken.append({"session_id": target.client, "actor": act.get("actor")})
                elif act.get("decision") == "spawn":
                    spawn_argv = wake.spawn_command(project=project, title=text[:60])
                    if spawn_argv is None:
                        raise ValueError("no spawn command configured in wake.json")
                    words = await asyncio.to_thread(wake.message, heard, act.get("actor") or "worker")
                    tid, err = await wake.spawn(spawn_argv, words)
                    if err is not None:
                        raise ValueError(f"spawn failed: {err}")
                    spawned.append({"thread_id": tid, "actor": act.get("actor"), "reason": act.get("reason")})
        return {"ok": True, "modality": plan.get("modality"), "actions": plan.get("actions", []), "woken": woken, "spawned": spawned}

    @staticmethod
    async def _tell_agents(s, agents: list[dict]) -> None:
        with suppress(ConnectionClosed):  # the app left; its next session gets the list on create
            await s.emit("agents.updated", agents=agents)

    async def sweep_agents(self, every_s: float = 15.0) -> None:
        """Agents that went quiet leave the app's list within every_s of their TTL."""
        while True:
            await asyncio.sleep(every_s)
            self.hearing.sweep()

    @property
    def owner_only(self) -> bool:
        return self._owner_token is not None

    def owner_proof(self, data) -> str | None:
        """The brain's answer when `data` proves the owner token, else None.
        Pops the owner fields so nothing after this sees them."""
        nonce = data.pop("owner_nonce", None)
        presented = data.pop("owner_proof", None)
        data.pop("owner_token", None)  # the old form: the raw token is no longer accepted
        token = self._owner_token
        if token is None or not _valid_nonce(nonce) or not isinstance(presented, str) or nonce in self._nonces:
            return None
        if not hmac.compare_digest(presented.encode(), owner_proof(token, OWNER_APP_ROLE, nonce).encode()):
            return None
        self._nonces.add(nonce)
        return owner_proof(token, OWNER_BRAIN_ROLE, nonce)

    def is_owner(self, data) -> bool:
        return self.owner_proof(data) is not None

    async def websocket(self, ws):
        if ws.request.path != "/v1/session":
            await ws.close(1008, "expected /v1/session")
            return
        s = Session(self.cfg, ws, task_ids=self.task_ids, hearing=self.hearing)
        s.fan_rows = lambda: self.fan_rows  # the actor rows the fan-out reaches (V23, V32)
        try:
            async with asyncio.timeout(10):
                raw = await ws.recv()
            if not isinstance(raw, str):
                raise ValueError
            first = json.loads(raw)
            if not isinstance(first["data"], dict):
                raise ValueError
            if first["type"] != "session.create":
                raise ValueError
            proof = self.owner_proof(first["data"])  # pops the owner fields before anything sees the data
            if proof is None and self.owner_only:
                # The app's brain: another local process or user gets no
                # session, so no planning on the user's keys and no notes.
                await ws.close(1008, "this brain serves only the app that started it")
                return
            s.owner = proof is not None
            s.owner_proof = proof
            await s.create(first["data"])
            self.sessions.add(s)
            await s.emit("agents.updated", agents=self.hearing.agents())
            await s.emit("actors.updated", actors=self.actors)
            await s.emit("placed.updated", items=self.placed_items)
            async for msg in ws:
                try:
                    await s.receive(msg)
                except DryRunOnly as exc:
                    await s.emit("error", code="dry_run_only", message=str(exc))
                except MissingKey as exc:
                    await s.emit("error", code="missing_key", message=str(exc))
                except (
                    ValueError,
                    TypeError,
                    KeyError,
                    AttributeError,
                    RecursionError,
                    OverflowError,
                    SyntaxError,
                    struct.error,
                    OSError,
                ):
                    await s.emit(
                        "error",
                        code="bad_event",
                        message="Invalid event or busy session",
                    )
        except (ValueError, TypeError, KeyError, IndexError, RecursionError, TimeoutError):
            await ws.close(1008, "invalid session.create or missing consent")
        except ConnectionClosed:
            pass
        finally:
            self.sessions.discard(s)
            await s.close()

    async def stay_present(self, reader, writer, client, req) -> None:
        """An MCP server says its chat is open for as long as it holds this connection (op `present`), so speech
        for that chat wakes it however long ago it last called. `ago_s` says how long ago it last called the brain
        (who spoke last stays who spoke last across a brain restart); `name` is the name it last listened under."""
        try:
            if not isinstance(client, str):
                raise ValueError("present needs a client")
            connection = self.hearing.listeners[client]
            ago = req.get("ago_s")
            if isinstance(ago, (int, float)) and not isinstance(ago, bool) and 0 <= ago <= 30 * 86400:
                connection.active = self.hearing.clock() - ago
            if (name := clean_name(req.get("name"))) is not None and listener_id(
                client, name
            ) not in self.hearing.listeners:
                named = self.hearing.touch(listener_id(client, name), connection.kind, name, connection.where)
                named.active = connection.active
            connection.present += 1
            self.hearing.changed()
            try:
                writer.write(json.dumps({"value": "present"}).encode() + b"\n")
                await writer.drain()
                while await reader.read(1024):
                    pass  # held until the MCP server exits (its chat closed)
            finally:
                connection.present -= 1
                self.hearing.changed()
        except (ValueError, ConnectionError, OSError):
            pass
        finally:
            writer.close()

    async def listen(self, reader, client, req) -> dict | None:
        """The next utterance for `client`; None after the timeout or once
        the caller hangs up (its end of the connection closes)."""
        if not isinstance(client, str):
            raise ValueError("listen needs a client")
        if not self.sessions:
            raise ValueError(NOT_RUNNING)
        timeout_s = req.get("timeout_s", 60)
        if not isinstance(timeout_s, (int, float)) or isinstance(timeout_s, bool):
            raise ValueError("invalid timeout_s")
        gone = asyncio.ensure_future(reader.read(1))
        try:
            heard = await self.hearing.next(
                client, req.get("name"), float(timeout_s), gone, background=req.get("background") is True
            )
            if heard is not None:
                heard["id"] = listener_id(client, clean_name(req.get("name")))  # who to give it back to
            return heard
        finally:
            gone.cancel()

    async def control(self, reader, writer, *, token=None):
        # Tracked so a brain shutdown can cancel it (cancel_control).
        task = asyncio.current_task()
        self._control_tasks.add(task)
        client = heard = None
        try:
            try:
                async with asyncio.timeout(5):
                    line = await reader.readline()
                req = json.loads(line)
                if token is not None:  # Windows loopback port: anyone local can connect
                    presented = req.pop("token", None) if isinstance(req, dict) else None
                    if not isinstance(presented, str) or not hmac.compare_digest(presented, token):
                        raise ValueError("unauthorized")
                # Each MCP client names itself: its calls make it the most
                # recently active listener (hearing.py).
                client = req.pop("client", None)
                kind = req.pop("kind", None)
                where = wake.clean_where(req.pop("where", None))  # which chat it is, to wake it (wake.py)
                if client is not None:
                    self.hearing.touch(client, kind, where=where)
                if req.get("op") == "present":
                    await self.stay_present(reader, writer, client, req)
                    return
                if req.get("op") == "listen":
                    result = {"value": (heard := await self.listen(reader, client, req))}
                elif req.get("op") == "mic":  # the one row a gesture writes: {"op": "mic", "state": "paused"|"open"}
                    for s in list(self.sessions):
                        await s.set_mic(req.get("state"), how=str(req.get("how") or client or "control")[:40])
                    result = {"value": "ok"}
                elif req.get("op") == "whoami":
                    if not isinstance(client, str):
                        raise ValueError("whoami needs a client")
                    result = {"value": self.hearing.whoami(client)}
                elif req.get("op") == "put":
                    put_req = {k: v for k, v in req.items() if k != "op"}
                    if not put_req.get("made_by"):
                        agent = self.hearing.agent_of(client) if client else None
                        put_req["made_by"] = (agent.name or agent.kind) if agent else (client or "person")
                    placed, next_items = await asyncio.to_thread(placed_items.put_item, self.placed_items, put_req)
                    self.set_placed_items(next_items)
                    result = {"value": {"placed": placed, "count": len(next_items)}}
                elif req.get("op") == "clear_placed":
                    filt = {k: v for k, v in req.items() if k != "op"}
                    removed, next_items = await asyncio.to_thread(placed_items.clear_items, self.placed_items, filt)
                    self.set_placed_items(next_items)
                    result = {"value": {"removed": removed, "count": len(next_items)}}
                elif req.get("op") == "list_placed":
                    filt = {k: v for k, v in req.items() if k != "op"}
                    items = await asyncio.to_thread(placed_items.list_items, self.placed_items, filt)
                    result = {"value": {"items": items}}
                elif req.get("op") == "trigger":
                    result = {"value": await self.handle_trigger(req, client or "person")}
                elif not self.sessions:
                    result = {"offline": True}
                elif len(self.sessions) > 1:
                    raise ValueError("connect only one app for MCP control")
                else:
                    # The voice the app set for this agent's name wins over the one
                    # its MCP server was started with (FREEFALL_VOICE).
                    if req.get("op") in ("act", "run_task"):
                        if voice := self.hearing.voice_for(client):
                            req["voice"] = voice
                        # Whose lines these are, for the conversation rows (conversation.py).
                        agent = self.hearing.agent_of(client) if client else None
                        req["by"] = (agent.name or agent.kind) if agent else None
                    result = {"value": await next(iter(self.sessions)).call(**req)}
            except ValueError as exc:
                result = {"error": str(exc)}
            except Exception:
                result = {"error": "control request failed"}
            try:
                writer.write(json.dumps(result).encode() + b"\n")
                await writer.drain()
            except (ConnectionError, OSError):
                if heard is not None:
                    self.hearing.give_back(heard.pop("id"), heard)  # never lost to a caller that hung up
        finally:
            # Also on cancellation, which propagates: nothing is answered then.
            self._control_tasks.discard(task)
            writer.close()

    async def cancel_control(self) -> None:
        """Brain shutdown: cancel the control requests still running and wait
        for them to end. Without this, closing the control server waits for
        each one (Python 3.12 waits for open connections), so a request that
        waits on the app (observe before the first frame) held the shutdown
        for seconds before the app sessions closed (public #974)."""
        tasks = [t for t in self._control_tasks if t is not asyncio.current_task() and not t.done()]
        for t in tasks:
            t.cancel()
        if tasks:
            await asyncio.gather(*tasks, return_exceptions=True)


class _WindowsControl:
    """Loopback control server plus its endpoint file, removed on exit."""

    def __init__(self, server, path):
        self.server = server
        self.path = path

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc):
        self.path.unlink(missing_ok=True)
        self.server.close()
        await self.server.wait_closed()
        return False


async def _start_windows_control(hub, path):
    token = secrets.token_hex(32)
    server = await asyncio.start_server(lambda r, w: hub.control(r, w, token=token), "127.0.0.1", 0, limit=256 << 10)
    path = Path(path)
    tmp = None
    try:
        fd, name = tempfile.mkstemp(dir=str(path.parent), prefix=path.name + ".", suffix=".tmp")
        tmp = Path(name)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(json.dumps({"port": server.sockets[0].getsockname()[1], "token": token}))
        os.replace(tmp, path)
    except BaseException:
        if tmp is not None:
            tmp.unlink(missing_ok=True)
        server.close()
        await server.wait_closed()
        raise
    return _WindowsControl(server, path)


class _ProbeFilter(logging.Filter):
    """Drop websockets' "opening handshake failed" traceback when the peer was
    only checking the port: the macOS app connects and closes to see whether a
    brain is listening, and plain HTTP clients send `Connection: close`. Any
    other handshake failure keeps its traceback."""

    def filter(self, record: logging.LogRecord) -> bool:
        if record.getMessage() != "opening handshake failed" or not record.exc_info:
            return True
        exc = record.exc_info[1]
        probe = isinstance(exc, InvalidUpgrade) or (
            isinstance(exc, InvalidMessage) and isinstance(exc.__cause__, EOFError)
        )
        return not probe


def ws_logger() -> logging.Logger:
    log = logging.getLogger("xdive.server.ws")
    if not any(isinstance(f, _ProbeFilter) for f in log.filters):
        log.addFilter(_ProbeFilter())
    return log


async def serve(host, port, cfg):
    hub = Hub(cfg, owner_token=take_owner_token())
    path = socket_path(port)
    async with listen(hub.websocket, host, port, max_size=8 << 20, origins=[None], logger=ws_logger()):
        if sys.platform == "win32":
            control = await _start_windows_control(hub, path)
        else:
            control = await asyncio.start_unix_server(hub.control, path)
        async with control:
            refresh = asyncio.create_task(hub.refresh_actors_forever())
            try:
                await hub.sweep_agents()
            finally:
                refresh.cancel()
                # Before the control server closes: it would wait for them.
                await hub.cancel_control()
