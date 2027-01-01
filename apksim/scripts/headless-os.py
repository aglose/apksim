#!/usr/bin/env python3
"""Two or three APKs on one headless device, without a display or a standby pool."""
import argparse
import asyncio
from dataclasses import dataclass
import itertools
import os
import re
import signal
import sys
from pathlib import Path

MARK = b"[apksim] system: "
LIMIT = 2 << 20  # One line, including the base64 Parcel.
STARTUP_TIMEOUT = 30


async def control(port, command):
    reader, writer = await asyncio.open_connection("127.0.0.1", port)
    try:
        writer.write((command + "\n").encode())
        await writer.drain()
        reply = await reader.readline()
        if not reply:
            raise ConnectionError("control port closed")
        return reply
    finally:
        writer.close()


class App:
    """One child. It can exec a fresh JVM under the same PID, sometimes even on the same port."""

    def __init__(self, session, apk):
        self.session, self.role, self.apk = session, session.installed[apk], apk
        self.port = None
        self.ready = asyncio.Event()
        self.serial = asyncio.Lock()
        self.pending = set()
        self.queued = 0
        # Stagger cold launches until the previous app handles its first command or asks for
        # another app itself. Waiting for that command's reply in the latter case could deadlock.
        self.started = asyncio.Event()
        previous, session.last_start = session.last_start, self.started
        self.spawn = asyncio.create_task(self.launch(previous))
        self.task = asyncio.create_task(self.run())

    async def launch(self, previous):
        if previous:
            await previous.wait()
        if self.session.stop.is_set():
            return None
        args = [self.session.launcher, "--no-defaults", "--headless", "--control", "auto"]
        if self.session.engine == "art":
            args.extend(("--engine", "art", "--processes", "one", "--no-relaunch-on-exit"))
        for apk in self.session.installed:
            if apk != self.apk:
                args.extend(("--peer", apk))
        if self.role != "app":
            args.append("--no-activity")
        return await asyncio.create_subprocess_exec(
            *args, self.apk, stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT, limit=LIMIT, start_new_session=True,
            env=dict(os.environ, APKSIM_STANDBY="0", APKSIM_APK_AOT_AUTO="0", APKSIM_NO_TRAIN="1"))

    def send(self, command, aside=False, token=None):
        # Only setup traffic comes through here. Binder transactions use the apps' own persistent connection.
        if len(self.pending) >= 128 or self.queued + len(command) > (8 << 20):
            self.session.fail("too many outstanding system commands")
            return
        self.queued += len(command)

        async def deliver():
            if token is not None:
                route = self.session.routes.get(token)
                if route is None:
                    return  # cancelled while waiting for startup or for another command
                if self is route.target:
                    route.sent = True
            answer = await asyncio.wait_for(control(self.port, command), 30)
            if token is not None and answer.strip() != b"ok":
                self.session.failed(token, self)
            elif answer.startswith(b"error: write lease"):
                self.session.fail(f"{self.role} control port is claimed by another writer")

        async def dispatch():
            try:
                if aside:
                    # A provider answer must get through while a receiver inside the preceding command
                    # is waiting for that provider. Only a running app can have asked for it.
                    await deliver()
                else:
                    async with self.serial:
                        await self.ready.wait()  # run() owns the startup deadline, after launch
                        await deliver()
            except (OSError, asyncio.TimeoutError, ValueError) as exc:
                if token is not None:
                    self.session.failed(token, self)
                verb = command.split(" ", 2)[:2] if command.startswith("system ") else [command]
                print(f"[os] {self.role} {' '.join(verb)} failed ({type(exc).__name__})", file=sys.stderr)
            finally:
                self.started.set()

        def finished(task):
            # Also runs if cancelled before dispatch's first instruction.
            self.queued -= len(command)
            self.pending.discard(task)
            if not task.cancelled() and task.exception():
                self.session.fail(f"{self.role} dispatch failed ({type(task.exception()).__name__})")

        task = asyncio.create_task(dispatch())
        self.pending.add(task)
        task.add_done_callback(finished)

    async def cancel_pending(self):
        tasks = list(self.pending)
        for task in tasks:
            task.cancel()
        if tasks:
            await asyncio.gather(*tasks, return_exceptions=True)

    async def run(self):
        proc = await self.spawn
        if proc is None:
            await self.cancel_pending()
            return 0
        loop = asyncio.get_running_loop()

        def timed_out():
            message = f"{self.role} did not announce its control port"
            if self is self.session.app:
                self.session.fail(message)
            elif proc.returncode is None:
                # No control channel to quit over. Reap through the same path as a peer crash:
                # cancel only its callers' requests and allow a fresh launch.
                print(f"[os] {message}", file=sys.stderr)
                proc.kill()

        deadline = loop.call_later(STARTUP_TIMEOUT, timed_out)
        try:
            while True:
                line = await proc.stdout.readline()
                if not line:
                    break
                if line.startswith(MARK):
                    if not self.session.stop.is_set():
                        self.session.route(self, line[len(MARK):].rstrip(b"\n").decode(errors="replace"))
                elif line.startswith(b"[apksim] restart: ") and line.endswith(b"; launching it again\n"):
                    # Restarts.exiting replaces the process image. IDs restart at 1, so retire the old
                    # bindings and callbacks before accepting any messages from the new JVM.
                    self.port = None
                    self.ready.clear()
                    deadline.cancel()
                    deadline = loop.call_later(STARTUP_TIMEOUT, timed_out)
                    self.session.drop(self)
                    await self.cancel_pending()
                elif self.port is None and (m := re.fullmatch(rb"\[apksim\] control port (\d+)\n", line)):
                    self.port = int(m[1])
                    deadline.cancel()
                    self.ready.set()
                    print(f"[os] {self.role} control port {self.port}", flush=True)
                else:
                    sys.stderr.buffer.write(b"[" + self.role.encode() + b"] " + line)
            return await proc.wait()
        finally:
            deadline.cancel()
            await self.cancel_pending()

    async def close(self):
        # A signal can arrive during spawn. Always reap the child, including one still starting.
        try:
            proc = await self.spawn
        except OSError:
            return  # run() reports this
        if proc is None or proc.returncode is not None:
            return
        if self.task.done():
            # A protocol limit stopped the reader. Drain its pipe so asyncio can finish wait().
            proc.kill()
            await proc.communicate()
            return
        if self.port:
            try:
                # Successful quit closes the connection. A reply means it did not quit (e.g. a write lease).
                await asyncio.wait_for(control(self.port, "quit"), 2)
                proc.terminate()
            except (ValueError, asyncio.TimeoutError):
                proc.terminate()
            except OSError:
                pass
        else:
            proc.terminate()
        try:
            await asyncio.wait_for(proc.wait(), 4)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()


@dataclass
class Route:
    caller: App
    rid: str
    target: App
    kind: str
    sent: bool = False
    answered: bool = False

    def release(self, token):
        # Provider acquisition owns no ServiceConnection on the server.
        if self.kind == "bind" and self.sent:
            self.target.send(f"system unbind {token}")


class Session:
    def __init__(self, launcher, app, peer, third=None, *, engine="apksim"):
        self.engine = engine
        self.launcher = launcher
        self.stop = asyncio.Event()
        self.failure = None
        self.tokens = itertools.count(1)
        self.routes = {}  # system token -> Route
        self.installed = {app: "app", peer: "peer"}
        if third:
            self.installed[third] = "peer2"
        self.running = {}
        self.last_start = None
        self.app = self.start(app)

    def start(self, apk):
        child = self.running[apk] = App(self, apk)
        child.task.add_done_callback(lambda task: self.exited(child, task))
        return child

    def fail(self, message):
        if not self.stop.is_set():
            self.failure = message
            self.stop.set()

    def exited(self, dead, task):
        dead.started.set()
        if self.stop.is_set():
            return
        if dead is self.app or task.exception():
            self.stop.set()
            return
        del self.running[dead.apk]
        self.drop(dead)
        try:
            print(f"[os] {dead.role} exited {task.result()}", flush=True)
        except OSError:
            self.fail("cannot report peer exit")

    def drop(self, dead):
        for token, route in list(self.routes.items()):
            if route.caller is dead:
                del self.routes[token]
                route.release(token)
            elif route.target is dead:
                self.end(token)

    def waiting_for_result(self, caller):
        return any(r.caller is caller and r.kind == "start" for r in self.routes.values())

    def failed(self, token, destination):
        route = self.routes.get(token)
        if not route or (destination is route.target and route.answered):
            return  # a bound message already proved the bind succeeded, even if its control reply was lost
        route.release(token)
        self.end(token)

    def end(self, token, result="0 -"):
        route = self.routes.pop(token, None)
        if route:
            if route.kind == "start":
                route.caller.send(f"system result {route.rid} {result}")
                if not self.waiting_for_result(route.caller):
                    route.caller.send("resume")
            else:
                route.caller.send(f"system unbound {route.rid}", aside=route.kind == "provider")

    def route(self, src, line):
        src.started.set()
        # An app can print arbitrary lines. Only preselected APKs are targets, never a path to launch
        # from the message. No embedded CR (Java readLine would treat that as a second control command).
        if "\r" in line:
            return
        verb = line.partition(" ")[0]
        if verb in ("start", "bind", "provider", "broadcast"):
            # The final field is a path and can contain spaces. Broadcasts have no request id.
            fields = line.split(" ", 2 if verb == "broadcast" else 3)
            if verb == "broadcast":
                fields.insert(1, "0")
            if len(fields) == 4 and re.fullmatch(r"[0-9]{1,10}", fields[1]) and re.fullmatch(r"[a-zA-Z0-9+/]+=*", fields[2]):
                self.request(src, *fields)
            return

        if m := re.fullmatch(r"unbind ([0-9]+)", line):
            for token, route in list(self.routes.items()):
                if route.caller is src and route.rid == m[1] and route.kind != "start":
                    del self.routes[token]
                    route.release(token)
            return
        reply = line.split(" ", 2)
        if len(reply) < 2 or not re.fullmatch(r"[0-9]{1,10}", reply[1]):
            return
        token = int(reply[1])
        route = self.routes.get(token)
        if not route or route.target is not src:
            return
        data = reply[2] if len(reply) == 3 else ""
        if route.kind == "start":
            if verb == "result" and re.fullmatch(r"-?[0-9]+ (?:-|[a-zA-Z0-9+/]+=*)", data):
                self.end(token, data)
        elif verb == "unbound" and not data:
            self.end(token)
        elif verb == "bound" and not route.answered and re.fullmatch(r"(?:0|[0-9]{1,5}:[0-9a-f]{1,16}) [0-9]+", data):
            route.answered = True
            route.caller.send(f"system bound {route.rid} {data}", aside=route.kind == "provider", token=token)

    def request(self, src, verb, rid, payload, path):
        if verb == "broadcast" and path == "-":
            for dst in self.running.values():
                if dst is not src and dst.ready.is_set():
                    dst.send(f"system broadcast {payload}")
            return
        if path not in self.installed or path == src.apk:
            return
        dst = self.running.get(path) or self.start(path)
        if verb == "broadcast":
            dst.send(f"system broadcast {payload}")
            return
        token = 0
        if verb != "start" or rid != "0":
            if len(self.routes) >= 1024:
                raise RuntimeError("too many outstanding requests")
            token = next(self.tokens)
            if verb == "start" and not self.waiting_for_result(src):
                src.send("home")
            self.routes[token] = Route(src, rid, dst, verb)
        if verb == "start":
            dst.send(f"system deliver {token} {payload}", token=token or None)
        else:
            dst.send(f"system bind {token} {payload}", token=token)


async def run(launcher, *paths, engine="apksim"):
    session = Session(launcher, *paths, engine=engine)
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        asyncio.get_running_loop().add_signal_handler(sig, session.stop.set)
    try:
        await session.stop.wait()
    finally:
        session.stop.set()
        apps = list(session.running.values())
        for a in apps:
            a.started.set()  # let queued launches observe stop without starting another JVM
        await asyncio.gather(*(a.close() for a in apps))
        statuses = await asyncio.gather(*(a.task for a in apps))
    if session.failure:
        raise RuntimeError(session.failure)
    return statuses[0]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(prog="apksim os --headless", description=__doc__, allow_abbrev=False)
    parser.add_argument("--engine", choices=("apksim", "art"), default="apksim")
    parser.add_argument("app", type=Path)
    parser.add_argument("peer", type=Path)
    parser.add_argument("third", type=Path, nargs="?")
    args = parser.parse_args(sys.argv[2:])
    paths = [str(p.resolve()) for p in (args.app, args.peer, args.third) if p]
    if any(not p.endswith(".apk") or not os.path.isfile(p) or "\n" in p or "\r" in p for p in paths):
        parser.error("expected local .apk files")
    if any(os.path.samefile(a, b) for a, b in itertools.combinations(paths, 2)):
        parser.error("choose different APKs")
    try:
        sys.exit(asyncio.run(run(sys.argv[1], *paths, engine=args.engine)))
    except (OSError, RuntimeError, ValueError) as e:
        sys.exit(f"apksim os --headless: {e}")
