#!/usr/bin/env python3
"""Run a Maestro test against an isolated headless device. The default engine needs the maestro CLI (run
with 2.2.0 and 2.13.0), grpcio and adb; ART needs exactly Maestro 2.2.0's libraries."""
import argparse
import asyncio
import fcntl
import hashlib
import os
import signal
import subprocess
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile
import time
import zipfile

os.environ.setdefault("GRPC_ENABLE_FORK_SUPPORT", "0")
try:
    import grpc
except ImportError:
    grpc = None  # said with whatever else is missing, below

ROOT = Path(__file__).resolve().parents[1]
LOCAL = "127.0.0.1"
STOPPED = "App stopped. Run launchApp or openLink first."
# The driver's answer (a ViewHierarchyResponse) with no app on screen.
EMPTY = b"""<?xml version='1.0' encoding='UTF-8' standalone='yes' ?>\r\n<hierarchy rotation="0" />"""
EMPTY = b"\n" + bytes([len(EMPTY)]) + EMPTY
# The runtime's exit line (Exits.java) once the user left the app: its last activity finished. Exit status 0 alone does
# not say so: an app's own crash handler, or a restart of its process, can end in System.exit(0).
LEFT = re.compile(rb"\[apksim\] exit 0: (the last activity, |no activity left)")
# The runtime's line (restart.md) for an app that started its own activity and then ended its process. The worker runs
# with --no-relaunch-on-exit, so the driver inside it ends too: this proxy starts the app again, as a device does.
RESTART = re.compile(rb"\[apksim\] restart: .*not launched again \(--no-relaunch-on-exit\)")
RESTARTS = 3  # within RESTART_WINDOW seconds: more is a loop, as in restart.md
RESTART_WINDOW = 60
# Calls that only read: one that finds the process gone in a restart is asked again of the new process. Any other call
# (a tap, text, a swipe, a key) may or may not have been done, so it fails.
RETRY = ("deviceInfo", "viewHierarchy", "isWindowUpdating", "screenshot")
ENDING = 3  # seconds a call that lost the process waits for it to end


async def adb(*args):
    proc = await asyncio.create_subprocess_exec("adb", *args, stdout=asyncio.subprocess.PIPE,
                                                stderr=asyncio.subprocess.PIPE)
    try:
        output, error = await asyncio.wait_for(proc.communicate(), 60)
    finally:
        if proc.returncode is None:
            proc.kill()
            await proc.wait()
    if proc.returncode or (args[0] == "connect" and not output.startswith((b"connected to ", b"already connected to "))):
        raise RuntimeError(f"adb {args}: {(output + error).decode(errors='replace').strip()}")
    return output.decode().strip()


# The calls the CLI makes before a flow's first command, which need no screen: the run's first process stays without an
# activity through them (a device has no app on screen before launchApp, and an app that calls its backend as it starts
# would use up a counted mock answer).
IDLE = ("deviceInfo", "isWindowUpdating", "addMedia", "enableMockLocationProviders", "setLocation", "disableLocationUpdates")


class Answer(bytes):
    """What a finished shell line printed, and its exit status."""
    status = 0


# init's rules, as PropSpec.java has them for a running app's setprop.
PROP_NAME = re.compile(r"(?!\.)(?!.*\.\.)[A-Za-z0-9_.@:-]+(?<!\.)")
PROP_VALUE_MAX = 91

# One plain command, its quotes read as AdbShell.parse reads them (shlex keeps the backslash of "\$" in double quotes).
PIECE = r"""'[^']*'|"(?:[^"\\]|\\.)*"|\\.|[^\s'"\\;&|<>()]"""
PLAIN_COMMAND = re.compile(rf"(?:{PIECE}|[ \t])*", re.S)


def plain_words(line):
    """The words of a line that is one command; None for one with an operator, a redirection or an open quote."""
    if not PLAIN_COMMAND.fullmatch(line):
        return None

    def unquoted(piece):
        text = piece[0]
        return text[1:-1] if text[0] == "'" else re.sub(r"\\(.)", r"\1", text[1:-1] if text[0] == '"' else text, flags=re.S)
    return [re.sub(PIECE, unquoted, word[0], flags=re.S) for word in re.finditer(rf"(?:{PIECE})+", line, re.S)]


class Device(grpc.GenericRpcHandler if grpc else object):
    """The CLI keeps one gRPC channel and one adb transport for the entire flow.
    Only their upstreams change when Android would replace the app process."""

    def __init__(self, apk, home, classes=None, props=()):
        self.apk, self.home = apk, home
        self.classes = classes  # (writable, seed) from classes_for, or None: the run translates its classes itself
        # System properties are the device's: `props` (--prop NAME=VALUE) are the launch options of the run's first process,
        # which writes this file, as each setprop after it does; every later process starts from it (SysProps.java).
        self.props, self.props_file = props, home / "system-properties"
        self.lock = asyncio.Lock()
        self.proc = self.serial = self.channel = self.driver = None
        self.package = None
        self.permissions = {}
        self.size = b""  # the driver's last DeviceInfo
        # Why no app runs, for a call that needs one; None once the flow stopped it or its last activity finished: the
        # device then shows its home screen (here an empty one). A crash, an exit of the app's own or a failed start is
        # not that, or `assertNotVisible` would pass on it.
        self.stopped = STOPPED
        # The worker's stderr: our end of its pipe, the start of the line it is on, and whether a line was LEFT.
        self.log, self.line, self.left = None, b"", False
        # Whether the worker's end was a restart of the app's own process, and when each one was started again.
        self.restarted, self.restarts = False, []
        # Whether the run's first process still has no activity: the flow's first launchApp or `am start` then starts it.
        self.lazy = False

    def read_log(self):
        """Passes on what the worker wrote on stderr so far, and looks for LEFT at the start of a line."""
        if self.log is None:
            return
        try:
            data = os.read(self.log, 1 << 20)  # more than a pipe holds: one read takes everything
        except BlockingIOError:
            return
        if not data:
            self.close_log()
            return
        lines = (self.line + data).split(b"\n")
        self.left = self.left or any(LEFT.match(line) for line in lines)
        self.restarted = self.restarted or any(RESTART.match(line) for line in lines)
        self.line = lines[-1][:200]
        try:
            sys.stderr.buffer.write(data)
            sys.stderr.buffer.flush()
        except OSError:
            pass  # nobody reads it any more: the worker must not block on it

    def close_log(self):
        if self.log is not None:
            asyncio.get_running_loop().remove_reader(self.log)
            os.close(self.log)
            self.log = None

    async def reap(self):
        # An app can exit without a stop command. Discard its transport before the next launch.
        if self.proc and self.proc.returncode is not None:
            self.read_log()  # what it wrote before it ended is in the pipe
            left = self.proc.returncode == 0 and self.left
            await self.stop()
            self.stopped = None if left else STOPPED
            if self.restarted and not left:
                await self.relaunch()

    async def relaunch(self):
        """The app restarted its own process: a device starts it again, at its launcher activity and without the
        flow's launch arguments, while the driver (here inside the worker) is still there for the CLI. The new process
        may restart before it is up (no adb port yet): that too is a restart, within the same limit."""
        while True:
            now = asyncio.get_running_loop().time()
            self.restarts = [t for t in self.restarts if now - t < RESTART_WINDOW]
            if len(self.restarts) >= RESTARTS:
                print(f"Maestro: the app restarted {RESTARTS} times within {RESTART_WINDOW} s, not starting it again", flush=True)
                return  # a loop: the app stays stopped
            self.restarts.append(now)
            try:
                await self.start(activity=True)
                return
            except Exception as e:
                # start has drained the worker's log: did the new process say it restarted, and not that it was left?
                if not (self.restarted and not self.left):
                    print(f"Maestro: the app restarted and did not start again: {e}", flush=True)
                    return

    async def start(self, line=None, activity=False):
        """A new process of the app, as a device starts a stopped one: with no activity, so that the first is the one that
        the driver's launchApp then starts or that `line`, an `am start`, does (issue 1240), with its intent. With
        `activity` it is at its launcher activity. Returns line's Answer."""
        self.stopped = STOPPED
        self.lazy = False
        try:
            answer = await self._start(line, activity)
            if answer is not None and answer.status:
                await self.stop()  # nothing takes the intent: a device then leaves the app stopped
                self.stopped = answer.decode(errors="replace").strip()  # CLI 2.2.0 ignores a shell line's status
            return answer
        except BaseException:
            await self.stop()
            raise

    async def _start(self, line, activity):
        env = dict(os.environ, APKSIM_HOME=str(self.home), APKSIM_STANDBY="0", APKSIM_APK_AOT="0", APKSIM_NO_TRAIN="1")
        # Inherited from the caller, they would open folders this run shares nothing in.
        env.pop("APKSIM_MAESTRO_CLASSES", None)
        env.pop("APKSIM_MAESTRO_SEED", None)
        if self.classes:  # the launcher reads the seed and writes only its folder (apksim's sandbox rules)
            env["APKSIM_MAESTRO_CLASSES"], env["APKSIM_MAESTRO_SEED"] = map(str, self.classes)
        permissions = ",".join(op + name for name, op in self.permissions.items())
        # A pipe of our own, not asyncio's: Process.wait() can wait for that one's end, which a child of the app may hold.
        self.log, stderr = os.pipe()
        self.line, self.left, self.restarted = b"", False, False
        os.set_blocking(self.log, False)
        asyncio.get_running_loop().add_reader(self.log, self.read_log)
        try:
            self.proc = await asyncio.create_subprocess_exec(
                ROOT / "apksim", "--headless", "--adb", "auto", "--no-relaunch-on-exit",
                *([] if activity else ["--no-activity"]),
                *(arg for prop in self.props for arg in ("--prop", prop)),
                "--jvm", f"-Dapksim.propsFile={self.props_file}",
                "--jvm", "-Dapksim.maestroPermissions=" + permissions,
                "--jvm", "-Dapksim.picker=screen",
                # hideKeyboard presses Back: with a soft keyboard that closes it, without one Back reaches the app.
                "--soft-keyboard", self.apk, env=env, stderr=stderr)
        finally:
            os.close(stderr)
        port = self.home / "tmp" / str(self.proc.pid) / "adb.port"
        for _ in range(600):
            if self.proc.returncode is not None:
                raise RuntimeError("apksim exited during startup")
            if port.exists() and port.read_text().strip():
                break
            await asyncio.sleep(.05)
        else:
            raise TimeoutError("apksim adb startup")
        self.serial = "localhost:" + str(int(port.read_text()))
        await adb("connect", self.serial)
        package = await adb("-s", self.serial, "shell", "getprop", "apksim.package")
        if not re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]*(?:\.[a-zA-Z0-9_]+)*", package):
            raise RuntimeError("Invalid package name")
        if self.package and self.package != package:
            raise RuntimeError("APK changed during test")
        self.package = package
        # Before the driver, which takes a second to install: the activity follows Application.onCreate at once.
        answer = await self.shell(line) if line else None
        if answer is not None and answer.status:
            return answer
        print(f"Maestro: {package} started in PID {self.proc.pid}", flush=True)
        if self.driver:
            for name in ("maestro-app.apk", "maestro-server.apk"):
                result = await adb("-s", self.serial, "install", str(self.home / name))
                if "Success" not in result:
                    raise RuntimeError(result)
            await self.instrument()
        return answer

    async def launch(self):
        """Starts the launcher activity of the run's first process, with a home activity (the app's start, as apksim
        itself picks it) where there is no launcher one. Says so when neither starts. When the process ends under it, it
        is what reap makes of that: a new one after a restart of the app's own, or none."""
        asked = self.proc
        try:
            await self._launch()
        except (RuntimeError, OSError, asyncio.IncompleteReadError, asyncio.TimeoutError) as e:
            await self.ended(asked)
            if self.proc is asked:
                print(f"Maestro: the app did not start: {e or type(e).__name__}", flush=True)
            elif self.proc:
                await self.shell("apksim settle 3000")

    async def ended(self, proc):
        """Waits for a process that is on its way out, and reaps it (a restart is started again)."""
        try:
            await asyncio.wait_for(proc.wait(), ENDING)
        except asyncio.TimeoutError:
            pass
        await self.reap()

    async def _launch(self):
        for line in (f"monkey -p {self.package} -c android.intent.category.LAUNCHER 1",
                     f"am start -a android.intent.action.MAIN -c android.intent.category.HOME -p {self.package}"):
            answer = await self.shell(line)
            if not answer.status:
                # What comes next, a gesture perhaps, is for the first screen: laid out, not only started.
                await self.shell("apksim settle 3000")
                return
        print("Maestro: the app has no activity to start: " + answer.decode(errors="replace").strip(), flush=True)

    async def stream(self, service):
        """A byte stream to this specific worker, from the host adb server."""
        reader, writer = await asyncio.open_connection(LOCAL, 5037)
        for request in ("host:transport:" + self.serial, service):
            body = request.encode()
            writer.write(f"{len(body):04x}".encode() + body)
            if await reader.readexactly(4) != b"OKAY":
                writer.close()
                raise OSError(f"adb refused {request}")
        return reader, writer

    async def shell(self, line):
        """Runs a shell line, as it is, to its end. The same protocol as `adb shell`'s, without its process."""
        async def run():
            output = b""
            while True:
                kind, size = struct.unpack("<BI", await reader.readexactly(5))
                data = await reader.readexactly(size)
                if kind == 3:
                    answer = Answer(output)
                    answer.status = data[0]
                    return answer
                output += data
        reader, writer = await self.stream("shell,v2,raw:" + line)
        try:
            return await asyncio.wait_for(run(), 60)
        except asyncio.IncompleteReadError:
            raise RuntimeError("apksim exited during startup") from None
        finally:
            writer.close()

    async def instrument(self):
        # AdbServer maps the device port to a private loopback listener.
        result = await adb("-s", self.serial, "shell", "am instrument -e class "
                           "'dev.mobile.maestro.MaestroDriverService#grpcServer' -e port 7001 "
                           "dev.mobile.maestro.test/androidx.test.runner.AndroidJUnitRunner")
        if result:
            raise RuntimeError(result)
        port = await adb("-s", self.serial, "forward", "tcp:0", "tcp:7001")
        self.channel = grpc.aio.insecure_channel(f"{LOCAL}:{int(port)}", options=[
            ("grpc.max_receive_message_length", 64 << 20)])
        await asyncio.wait_for(self.channel.channel_ready(), 30)

    async def stop(self):
        if self.channel:
            await self.channel.close()
            self.channel = None
        if self.proc:
            if self.proc.returncode is None:
                self.proc.terminate()
                try:
                    await asyncio.wait_for(self.proc.wait(), 5)
                except asyncio.TimeoutError:
                    self.proc.kill()
                    await self.proc.wait()
            self.proc = None
            self.read_log()
        self.close_log()
        if self.serial:
            await adb("disconnect", self.serial)
            self.serial = None

    def service(self, details):
        async def call(request, context):
            async with self.lock:
                await self.reap()
                method = details.method.rpartition("/")[2]
                if self.lazy and self.proc and method not in IDLE:
                    self.lazy = False
                    if method != "launchApp":  # a flow with no launchApp: the app as its launcher starts it
                        await self.launch()
                home = {"viewHierarchy": EMPTY, "deviceInfo": self.size, "isWindowUpdating": b""}
                if not self.proc:
                    if self.stopped is None and method in home:
                        return home[method]
                    if method != "launchApp":
                        await context.abort(grpc.StatusCode.FAILED_PRECONDITION, self.stopped or STOPPED)
                    await self.start()
                elif method == "launchApp":
                    # The driver starts the activity as the app would, which leaves it behind the home screen.
                    await self.shell("apksim resume")
                asked = self.proc

                async def ask():
                    answer = await self.channel.unary_unary(details.method)(request, timeout=context.time_remaining())
                    if method == "deviceInfo":
                        self.size = answer  # the retry's too: the first read of a run may be the one that finds the restart
                    return answer
                try:
                    return await ask()
                except grpc.aio.AioRpcError as e:
                    if e.code() == grpc.StatusCode.UNAVAILABLE:
                        # The process may be on its way out, a second or so after its last activity finished, or
                        # because of what the call did (a restart, which reap starts again).
                        await self.ended(asked)
                        if not self.proc and self.stopped is None and method in home:
                            return home[method]
                        if self.proc and self.proc is not asked and method in RETRY:
                            # A read, and the app is a new process: ask its driver, once.
                            try:
                                return await ask()
                            except grpc.aio.AioRpcError as again:
                                await context.abort(again.code(), again.details())
                    await context.abort(e.code(), e.details())
        return grpc.unary_unary_rpc_method_handler(call)

    def clear(self):
        root = self.home / "cache" / "data" / self.package
        sd = root / "default.device" / "sdcard" / "Android"
        for path in (root / "default", sd / "data" / self.package, sd / "media" / self.package):
            # No worker is alive. Never traverse links left by app code, even in a parent.
            if path.resolve() != path:
                raise RuntimeError("Refusing to clear linked app data")
            if path.exists():
                shutil.rmtree(path)
        # The app-level locales the slot kept for the app (SlotDevice.setAppLocales): one file, the rest of the device stays.
        locales = root / "default.device" / "app-locales.properties"
        if locales.resolve() != locales:
            raise RuntimeError("Refusing to clear linked app data")
        locales.unlink(missing_ok=True)

    def read_props(self):
        """The device's properties by name. The app can write the file: a link it put there is not followed."""
        with os.fdopen(os.open(self.props_file, os.O_RDONLY | os.O_NOFOLLOW), encoding="utf-8", newline="") as f:
            return dict(prop.split("=", 1) for prop in f.read().split("\0") if prop)

    def stopped_prop(self, line):
        """The Answer to a plain `setprop NAME VALUE`, or `getprop NAME [DEFAULT]` of one that was set or that only
        somebody sets (debug., log.tag.), while no process runs: on a device neither needs the app. None for any other line, which does."""
        words = plain_words(line)
        if words is None:
            return None
        try:
            props = self.read_props()
        except (ValueError, OSError):  # no process has run yet
            return None
        if len(words) in (2, 3) and words[0] == "getprop" and (words[1] in props or words[1].startswith(("debug.", "log.tag."))):
            return Answer(props.get(words[1], words[2] if len(words) == 3 else "").encode() + b"\n")
        if len(words) != 3 or words[0] != "setprop":
            return None
        name, value = words[1:]
        why = (f"'{name}' is not a property name" if not PROP_NAME.fullmatch(name)
               else "a ro. property is set at the launch (--prop) or while the app runs" if name.startswith("ro.")
               else f"the value is longer than {PROP_VALUE_MAX} bytes" if len(value.encode()) > PROP_VALUE_MAX else None)
        if why:
            answer = Answer(f"Failed to set property '{name}' to '{value}': {why}\n".encode())
            answer.status = 1
            return answer
        props.pop(name, None)
        if value:
            props[name] = value
        new = self.props_file.with_name("system-properties.new")
        new.unlink(missing_ok=True)
        with open(new, "x", encoding="utf-8", newline="") as f:
            f.write("".join(f"{k}={v}\0" for k, v in props.items()))
        new.replace(self.props_file)
        return Answer()

    async def open(self, service):
        # Keep lifecycle commands outside the app. Never delete files underneath a live SQLite connection.
        cmd = service.partition(":")[2].strip() if service.startswith("shell") else ""
        if service == f"tcp:{self.driver}":
            return await asyncio.open_connection(LOCAL, self.grpc_port)
        async with self.lock:
            await self.reap()
            other = re.fullmatch(r"am (force-stop|kill) (?!" + re.escape(self.package or "") + r"$)\S+", cmd)  # another app's stop
            if self.lazy and self.proc and not other and re.match(r"(am (?!instrument )|input )", cmd):
                # A gesture or a broadcast first in a flow with no launchApp: the app is up for it, as it is on a device.
                # The flow's own start (openLink is an `am start`), or a stop, needs no launcher activity on top of it.
                if not re.match(r"am (start(-activity)?|force-stop|kill)\s", cmd):
                    await self.launch()
                self.lazy = False
            elif not other and re.match(r"(am (?!instrument )|input |monkey )", cmd):
                self.lazy = False
            if cmd in ("am force-stop " + self.package, "am kill " + self.package, "pm clear " + self.package):
                await self.stop()
                self.stopped = None
                self.restarts = []
                if cmd.startswith("pm clear"):
                    self.clear()
                    self.permissions.clear()
                    return b"Success\n"
                return b""
            permission = re.fullmatch(r"pm (grant|revoke) ([\w.]+) ([\w.]+)", cmd)
            if permission and permission[2] == self.package:
                self.permissions[permission[3]] = "+" if permission[1] == "grant" else "-"
                if not self.proc:
                    return b""
            if not self.proc:
                if cmd.startswith(("setprop ", "getprop ")) and (answer := self.stopped_prop(cmd)) is not None:
                    return answer
                # Maestro reads the manifest before force-stop. Package queries and pulling
                # the original APK must not run Application.onCreate on a stopped app.
                if cmd == f"pm list packages --user 0 {self.package}":
                    return f"package:{self.package}\n".encode()
                if cmd == f"pm list packages -f --user 0 | grep {self.package} | head -1":
                    return f"package:/data/app/base.apk={self.package}\n".encode()
                if service == "sync:":
                    return self.apk
                # The worker took its two installed driver packages with it. Maestro
                # checks for them at teardown, even when stopApp was the last command.
                if cmd in ("pm list packages --user 0 dev.mobile.maestro",
                           "pm list packages --user 0 dev.mobile.maestro.test"):
                    return b""
                # Back and Home leave the home screen as it is.
                if cmd in ("input keyevent 3", "input keyevent 4") and self.stopped is None:
                    return b""
                # openLink, or any other start of an activity.
                if re.match(r"(am start(-activity)?|monkey)\s", cmd):
                    return await self.start(cmd)
                raise RuntimeError(self.stopped or STOPPED)
            if cmd.startswith("am instrument ") and "dev.mobile.maestro.test/" in cmd:
                self.driver = int(re.search(r" -e port (\d+)", cmd)[1])
                await self.instrument()
                return None
            if not service.startswith(("shell:", "shell,v2,raw:", "exec:")) and service != "sync:":
                raise ValueError("unsupported adb service")
            return await self.stream(service)


# Device-side adb framing. Each OPEN gets an independent upstream stream, so replacing
# the worker does not disconnect the CLI. One unacknowledged write per stream.
async def transport(device, reader, writer):
    streams = {}
    limit = 256 << 10

    def send(tag, local, remote, data=b""):
        writer.write(struct.pack("<4s5I", tag, local, remote, len(data), 0,
                                 int.from_bytes(tag, "little") ^ 0xffffffff) + data)

    async def serve(remote, service, ack, incoming):
        upstream = pump = None
        try:
            target = await device.open(service)
            send(b"OKAY", remote, remote)
            if isinstance(target, Path):
                # sync v1 RECV for the single installed APK. Never open a client-supplied path.
                path = b"/data/app/base.apk"
                expected = b"RECV" + struct.pack("<I", len(path)) + path
                request = bytearray()
                while len(request) < len(expected):
                    request.extend(await incoming.get())
                    send(b"OKAY", remote, remote)
                    if not expected.startswith(request):
                        raise ValueError("unsupported sync request while stopped")
                with target.open("rb") as apk:
                    while chunk := apk.read(min(65536, limit - 8)):
                        send(b"WRTE", remote, remote, b"DATA" + struct.pack("<I", len(chunk)) + chunk)
                        await ack.wait()
                        ack.clear()
                send(b"WRTE", remote, remote, b"DONE" + bytes(4))
                await ack.wait()
                return
            if target is None:  # am instrument -w stays open until the CLI disconnects.
                message = b"Maestro driver ready\n"
                send(b"WRTE", remote, remote, struct.pack("<BI", 1, len(message)) + message)
                await asyncio.Future()
            if isinstance(target, bytes):
                if service.startswith("shell,v2"):
                    target = ((struct.pack("<BI", 1, len(target)) + target if target else b"")
                              + struct.pack("<BIB", 3, 1, getattr(target, "status", 0)))
                if target:
                    send(b"WRTE", remote, remote, target)
                    await ack.wait()
                return
            source, upstream = target

            async def upload():
                while True:
                    upstream.write(await incoming.get())
                    await upstream.drain()
                    send(b"OKAY", remote, remote)

            pump = asyncio.create_task(upload())
            while data := await source.read(limit):
                send(b"WRTE", remote, remote, data)
                await ack.wait()
                ack.clear()
        except Exception as e:
            print(f"Maestro adb: {e}", flush=True)
            if service.startswith("shell,v2,raw:"):
                message = f"FAILED: {e}\n".encode()
                send(b"OKAY", remote, remote)
                send(b"WRTE", remote, remote, struct.pack("<BI", 2, len(message)) + message + b"\3\1\0\0\0\1")
        finally:
            if pump:
                pump.cancel()
            if upstream:
                upstream.close()
            streams.pop(remote, None)
            send(b"CLSE", remote, remote)

    try:
        while True:
            tag, remote, local, size, _, _ = struct.unpack("<4s5I", await reader.readexactly(24))
            if size > limit:
                return
            data = await reader.readexactly(size)
            if tag == b"CNXN":
                if local < 4096:
                    return
                limit = min(limit, local)
                send(tag, 0x01000001, limit, b"device::ro.product.model=apksim;features=fixed_push_mkdir\0")
            elif tag == b"OPEN":
                if remote in streams:
                    return
                ack, queue = asyncio.Event(), asyncio.Queue(1)
                task = asyncio.create_task(serve(remote, data.rstrip(b"\0").decode(), ack, queue))
                streams[remote] = task, ack, queue
            elif remote in streams:
                task, ack, queue = streams[remote]
                if tag == b"OKAY":
                    ack.set()
                elif tag == b"WRTE":
                    queue.put_nowait(data)
                elif tag == b"CLSE":
                    task.cancel()
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    finally:
        for task, _, _ in streams.values():
            task.cancel()
        writer.close()


KEPT_DAYS = 14  # a maestro-classes folder of an APK not run for this long is removed at the next run
KEPT_MAX_BYTES = 2 << 30  # all of them together: past this, the least recently run go first (never a folder in use)
RUN_LOCK = "run.lock"  # in each folder: a run holds it shared while it runs, so no run's folder is removed under it
HELD = []  # this process's shared locks, kept until it ends (the kernel releases them then)


def classes_for(apk, state):
    """The translated classes of a maestro run of this APK: (writable, seed), or None when the run translates its own.
    The seed is the launcher's cache/classes under the state folder, only read. The writable folder is one per APK (its
    SHA-256) under cache/maestro-classes, so a volume on cache/ keeps it between runs and the next flow of the APK
    translates nothing it already has. An APK's folder holds no other APK's packs. Nothing is kept for an APK that is a
    folder (split APKs), a link is on the way, or the state folder cannot be written: the run goes on without it.
    Where the cache lives and how to clear it: docs/internals/adb.md "Translated classes"."""
    if not apk.is_file():  # a folder is a set of split APKs: they are translated in the run's own home
        return None
    root = state / "cache" / "maestro-classes"
    try:
        digest = hashlib.sha256()
        with open(apk, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                digest.update(chunk)
        name = digest.hexdigest()
        writable = root / name / "classes"
        # A link on the way (the APK's own folder is writable by the app under test, which could replace it with a link
        # to another APK's folder) is never followed: None, and the run translates its classes in its own home.
        if any(p.is_symlink() for p in (writable, writable.parent, root)):
            return None
        root.mkdir(parents=True, exist_ok=True)
        # The root lock (exclusive) covers the prune and this run's shared lock: a prune by another run cannot select
        # this run's folder between its start and its lock. It is released when the descriptor closes, after the lock.
        root_fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            fcntl.flock(root_fd, fcntl.LOCK_EX)
            prune_kept(root, name)
            writable.mkdir(parents=True, exist_ok=True)
            os.utime(writable.parent)  # the mtime is the time of the last run: prune_kept reads it
            # Held shared until the process ends: a prune by another run skips this folder. O_NOFOLLOW: a link is an error.
            lock = os.open(writable.parent / RUN_LOCK, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o644)
            fcntl.flock(lock, fcntl.LOCK_SH)
            HELD.append(lock)
        finally:
            os.close(root_fd)
        return writable.resolve(), (state / "cache" / "classes").resolve()
    except OSError as e:
        print(f"apksim maestro: the translated classes are not kept ({root}: {e.strerror}): the run translates them",
              file=sys.stderr)
        return None


def claim(folder):
    """An exclusive lock on a folder no run holds: its fd, -1 for a folder with no lock file (never run with one), or None
    while a run holds it or the lock cannot be opened (a link: kept, as it is not this run's to remove)."""
    try:
        fd = os.open(folder / RUN_LOCK, os.O_RDONLY | os.O_NOFOLLOW)
    except FileNotFoundError:
        return -1
    except OSError:
        return None
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return fd
    except OSError:  # BlockingIOError: a run holds it
        os.close(fd)
        return None


def tree_size(folder):
    """The bytes of the files under folder (links counted as links, not followed)."""
    total = 0
    for dirpath, _, names in os.walk(folder):
        for name in names:
            try:
                total += os.lstat(os.path.join(dirpath, name)).st_size
            except OSError:
                pass
    return total


def prune_kept(root, keep, max_bytes=None):
    """Removes the folders of other APKs that no run holds, whose last run is older than KEPT_DAYS, then, while all of them
    are more than max_bytes (KEPT_MAX_BYTES), the least recently run. Only real folders named by a SHA-256 are removed, a
    link is never followed (it is not a folder of the run's), and keep (this run's APK) is never removed."""
    if not root.is_dir():
        return
    max_bytes = KEPT_MAX_BYTES if max_bytes is None else max_bytes
    cutoff = time.time() - KEPT_DAYS * 86400
    folders = [e for e in root.iterdir() if not e.is_symlink() and e.is_dir()]
    sizes = {e: tree_size(e) for e in folders}
    total = sum(sizes.values())
    removable = []  # (last run, folder, lock fd) of the folders no run holds
    for entry in folders:
        if entry.name == keep or not re.fullmatch(r"[0-9a-f]{64}", entry.name):
            continue
        fd = claim(entry)
        if fd is not None:
            removable.append((entry.stat().st_mtime, entry, fd))
    for last, entry, fd in sorted(removable, key=lambda r: r[0]):
        if last < cutoff or total > max_bytes:
            shutil.rmtree(entry, ignore_errors=True)
            total -= sizes[entry]
        if fd >= 0:
            os.close(fd)  # also removed with its folder: the descriptor was the last reference to the file


async def run(args):
    main = asyncio.current_task()
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, main.cancel)
    with tempfile.TemporaryDirectory(prefix="apksim-maestro-") as tmp:
        home = Path(tmp).resolve()
        with zipfile.ZipFile(args.client) as jar:
            for name in ("maestro-app.apk", "maestro-server.apk"):
                jar.extract(name, home)
        if args.startup_cache:  # the launcher's, which found that it fits; links, which the launcher reads through
            for name in ("app.aot", "app.aot.root", "app.aot.release"):
                if (args.startup_cache / name).exists():
                    (home / name).symlink_to((args.startup_cache / name).resolve())
        state = args.state_folder or args.startup_cache  # the launcher's, kept whether or not its AOT cache fits
        device = Device(args.apk.resolve(), home, classes_for(args.apk, state) if state else None, args.prop)
        rpc = grpc.aio.server(options=[("grpc.max_receive_message_length", 64 << 20)])
        rpc.add_generic_rpc_handlers((device,))
        device.grpc_port = rpc.add_insecure_port(LOCAL + ":0")
        await rpc.start()
        try:
            await device.start()  # no activity until the flow's first command that needs the app
            device.lazy = True
            async with await asyncio.start_server(lambda r, w: transport(device, r, w), LOCAL, 0) as server:
                serial = "localhost:" + str(server.sockets[0].getsockname()[1])
                await adb("connect", serial)
                print(f"Maestro: adb -s {serial}", flush=True)
                try:
                    cli = await asyncio.create_subprocess_exec("maestro", "--device", serial, "test", *args.flow)
                    try:
                        return await cli.wait()
                    finally:
                        if cli.returncode is None:
                            cli.terminate()
                            await cli.wait()
                finally:
                    await adb("disconnect", serial)
        finally:
            await rpc.stop(None)
            await device.stop()


def run_art(parser, args):
    """Run Maestro's Orchestra against ART directly, without a companion APK or an adb server."""
    if not args.apk.is_file() or len(args.flow) != 1 or not Path(args.flow[0]).is_file():
        parser.error("ART requires one APK and one Maestro YAML flow")
    lib = args.client.resolve().parent
    if not args.client.is_file() or not (lib / "maestro-cli-2.2.0.jar").is_file():
        parser.error("ART requires Maestro 2.2.0 (use --client PATH/to/lib/maestro-client.jar)")
    bundled = ROOT / "work/jre/bin"
    java = os.getenv("APKSIM_JAVA") or (str(bundled / "java") if (bundled / "javac").is_file() else shutil.which("java"))
    if not java:
        parser.error("ART Maestro requires a JDK (java on PATH or APKSIM_JAVA)")
    with tempfile.TemporaryDirectory(prefix="apksim-art-maestro-") as tmp:
        cmd = [java, "-Djava.awt.headless=true", "-cp", str(lib / "*"), ROOT / "scripts/ArtMaestro.java",
               ROOT / "apksim", args.apk.resolve(), Path(args.flow[0]).resolve(), Path(tmp).resolve()]
        with subprocess.Popen(cmd, env=dict(os.environ, APKSIM_NO_DEFAULTS="1")) as runner:
            previous = signal.signal(signal.SIGTERM, lambda *_: runner.terminate())
            try:
                return runner.wait()
            finally:
                signal.signal(signal.SIGTERM, previous)
                if runner.poll() is None:
                    runner.terminate()


def check(parser, args):
    """Everything missing at once: the Linux image has none of it (docs/linux-docker.md "Maestro in Docker")."""
    cli = shutil.which("maestro")
    if not args.client:
        # The CLI on PATH has its own beside it; Maestro's installer puts both in ~/.maestro.
        beside = Path(cli).resolve().parent.parent / "lib/maestro-client.jar" if cli else None
        args.client = beside if beside and beside.is_file() else Path.home() / ".maestro/lib/maestro-client.jar"
    if getattr(args, "engine", None) == "art":
        return
    missing = [what for there, what in (
        (grpc, f"the grpcio package of {sys.executable} (python3 -m pip install grpcio in a virtual environment, "
               "or apt-get install python3-grpcio on Debian and Ubuntu)"),
        (shutil.which("adb"), "adb on PATH (Android's platform-tools, or apt-get install adb on Debian and Ubuntu)"),
        (cli, "maestro on PATH (the Maestro CLI; run with 2.2.0 and 2.13.0)"),
        (args.client.is_file(), f"{args.client} (part of the Maestro CLI; --client PATH before the APK names another)"),
    ) if not there]
    if missing:
        parser.error("missing:" + "".join("\n  - " + m for m in missing)
                     + "\nSee https://apksim.dev/latest/adb-device/#maestro")
    if os.getenv("ADB_SERVER_SOCKET") or os.getenv("ANDROID_ADB_SERVER_PORT", "5037") != "5037":
        parser.error("Maestro requires the default local adb server on port 5037")
    if not args.apk.exists():  # a folder can be a set of split APKs
        parser.error(f"cannot find the APK {args.apk}")
    if not args.flow:
        parser.error("supply a Maestro flow or directory")
    # The rest is `maestro test`'s own command line: the words before its first option are flows, and so is a later .yaml.
    option = next((i for i, a in enumerate(args.flow) if a.startswith("-")), len(args.flow))
    for i, a in enumerate(args.flow):
        if (i < option or a.endswith((".yaml", ".yml")) and a[0] != "-" and "=" not in a) and not Path(a).exists():
            parser.error(f"cannot find {a}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(prog="apksim maestro", description=__doc__)
    parser.add_argument("--engine", choices=("apksim", "art"), default="apksim")
    parser.add_argument("--client", type=Path, help="maestro-client.jar (default: the one of the maestro on PATH, else "
                                                    "~/.maestro/lib/maestro-client.jar)")
    parser.add_argument("--prop", action="append", default=[], metavar="NAME=VALUE",
                        help="an Android system property, set before the app starts (repeatable); setprop changes it for the rest of the run")
    parser.add_argument("--startup-cache", type=Path, help=argparse.SUPPRESS)  # the launcher's state folder, with its AOT cache
    parser.add_argument("--state-folder", type=Path, help=argparse.SUPPRESS)  # the launcher's state folder
    parser.add_argument("apk", type=Path)
    parser.add_argument("flow", nargs=argparse.REMAINDER, help="flows or a folder of them, and options of maestro test")
    args = parser.parse_args()
    if args.engine == "art" and args.prop:
        parser.error("--prop requires the default engine")
    check(parser, args)
    raise SystemExit(run_art(parser, args) if args.engine == "art" else asyncio.run(run(args)))
