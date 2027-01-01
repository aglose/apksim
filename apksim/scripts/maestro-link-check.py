#!/usr/bin/env python3
"""Checks how scripts/maestro.py starts the app, and what it does with a stopped one (issue 1240), without apksim, adb, grpcio or Maestro: a
stand-in worker says how it was launched and which shell lines it ran. launchApp and a link then start a new process with
no activity, so that the driver's intent or the CLI's line, as it is, brings the only one; what am refuses leaves the app stopped, and its words and status reach
the CLI; Home, Back and an empty screen are answered after stopApp and once the user left the app, but not after a
crash or an exit of the app's own. `python3 scripts/maestro-link-check.py [OTHER/maestro.py]`, about a second. The
real thing, by hand: scripts/maestro-link.yaml and scripts/maestro-launch.yaml."""
import asyncio
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import signal
import struct
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("maestro", sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "maestro.py"))
maestro = importlib.util.module_from_spec(spec)
spec.loader.exec_module(maestro)

PKG = "com.example.app"
VIEW = "am start -a android.intent.action.VIEW -d "
UNRESOLVED = b"Starting: Intent { }\nError: Activity not started, unable to resolve Intent { }\n"
bad = 0


def check(ok, what):
    global bad
    print(("ok   " if ok else "FAIL ") + what)
    bad += 0 if ok else 1


class Refused(Exception):
    pass


class Context:
    async def abort(self, code, details):
        raise Refused(details)

    def time_remaining(self):
        return 5


class RpcError(Exception):
    def code(self):
        return 14

    def details(self):
        return "Socket closed"


class Channel:
    """The driver's channel: every call answers its own name, or finds the process on its way out by the signal `dies`."""
    dies = None

    def __init__(self, device):
        self.device = device

    def unary_unary(self, method):
        async def call(request, timeout):
            if self.dies:
                self.device.proc.send_signal(self.dies)
                raise RpcError
            self.device.calls += ((method.rpartition("/")[2], self.device.proc.pid),)
            return method.rpartition("/")[2].encode()
        return call

    async def close(self):
        pass


class Device(maestro.Device):
    ran = ()
    nolauncher = nohome = False  # the stand-in's start of the launcher activity, or of a home one, fails
    restarts_at = "never"  # the shell line at which the app restarts its own process, once
    calls = ()  # the driver's, each with the process it reached

    async def instrument(self):
        self.channel = Channel(self)

    async def stream(self, service):
        self.ran += (service,)
        out, status = (UNRESOLVED, 1) if "other:" in service else (b"Starting: Intent { }\n", 0)
        if ("monkey " in service and self.nolauncher) or ("category.HOME" in service and self.nohome):
            out, status = b"** No activities found to run, monkey aborted.\n", 1
        reader = asyncio.StreamReader()
        restart = self.restarts_at in service
        if restart:
            self.restarts_at = "never"
            self.proc.send_signal(signal.SIGALRM)
        if "crash:" not in service and not restart:
            reader.feed_data(struct.pack("<BI", 1, len(out)) + out + struct.pack("<BIB", 3, 1, status))
        reader.feed_eof()
        return reader, types.SimpleNamespace(close=lambda: None)


async def shell(port, line):
    """The CLI's side of one adb stream: (stdout and stderr, exit status)."""
    reader, writer = await asyncio.open_connection("127.0.0.1", port)

    def send(tag, a, b, data=b""):
        writer.write(struct.pack("<4s5I", tag, a, b, len(data), 0, 0) + data)
    got = b""
    send(b"OPEN", 1, 0, b"shell,v2,raw:" + line.encode() + b"\0")
    while True:
        tag, _, _, size, _, _ = struct.unpack("<4s5I", await reader.readexactly(24))
        got += await reader.readexactly(size)
        if tag == b"WRTE":
            send(b"OKAY", 1, 1)
        if tag == b"CLSE":
            break
    writer.close()
    out, status = b"", None
    while got:
        kind, size = struct.unpack("<BI", got[:5])
        if kind == 3:
            status = got[5]
        else:
            out += got[5:5 + size]
        got = got[5 + size:]
    return out.decode(), status


async def run(tmp):
    launched = tmp / "launched"
    # USR1: Back from the last activity, whose exit line comes in two writes, behind more than one read's worth of log.
    # USR2: the app's own exit 0, as a crash handler or a restart ends. The traps are set before the port says it is up.
    (tmp / "apksim").write_text(f'#!/bin/sh\ntrap \'cat "{tmp}/log" >&2; printf "[apksim] exit 0: the last" >&2; sleep .1; '
                                'echo " activity, a.Main, finished" >&2; exit 0\' USR1\n'
                                'trap \'echo "I/App: [apksim] exit 0: the last activity, " >&2; '
                                'echo "[apksim] exit 0: the app called System.exit(0) on thread main" >&2; exit 0\' USR2\n'
                                # ALRM (not HUP: a job started with nohup ignores that): the app restarted its own process (Restarts.java's line, with the worker's --no-relaunch-on-exit).
                                'trap \'echo "[apksim] restart: the app set an AlarmManager alarm for .Main due in 100 ms before Runtime.exit(0), '
                                'restarting its process; not launched again (--no-relaunch-on-exit)" >&2; exit 0\' ALRM\n'
                                f'echo "$@" >> "{launched}"\n'
                                # `early` holds how many more launches restart before they are up (no adb port yet), `dead` makes
                                # one end at startup with no line: a worker whose startup fails.
                                f'[ -e "{tmp}/dead" ] && exit 1\n'
                                f'if [ -s "{tmp}/early" ]; then n=$(cat "{tmp}/early"); if [ "$n" -gt 0 ]; then echo $((n-1)) > "{tmp}/early"; '
                                'echo "[apksim] restart: the app started .Main 3 ms before Runtime.exit(0), restarting its process; '
                                'not launched again (--no-relaunch-on-exit)" >&2; exit 0; fi; fi\n'
                                'mkdir -p "$APKSIM_HOME/tmp/$$"\n'
                                'echo 1 > "$APKSIM_HOME/tmp/$$/adb.port"\nwhile :; do sleep .05; done\n')
    (tmp / "log").write_text("a line of the app's log\n" * 10000)
    (tmp / "apksim").chmod(0o755)

    async def adb(*args):
        return PKG if "getprop" in args else "Success"
    maestro.ROOT, maestro.adb = tmp, adb
    maestro.grpc = types.SimpleNamespace(
        StatusCode=types.SimpleNamespace(FAILED_PRECONDITION=9, UNAVAILABLE=14), unary_unary_rpc_method_handler=lambda call: call,
        aio=types.SimpleNamespace(AioRpcError=RpcError))
    log = io.BytesIO()  # what maestro.py passes on, which must not bury a FAIL above it
    maestro.sys = types.SimpleNamespace(stderr=types.SimpleNamespace(buffer=log))
    device = Device(tmp / "app.apk", tmp)
    device.driver = 7001

    async def call(method, request=b"\n\x0f" + PKG.encode()):
        try:
            return await device.service(types.SimpleNamespace(method="/maestro_android.MaestroDriver/" + method))(request, Context())
        except Refused as e:
            return str(e)
    launches = lambda: launched.read_text().splitlines() if launched.exists() else []
    server = await asyncio.start_server(lambda r, w: maestro.transport(device, r, w), "127.0.0.1", 0)
    port = server.sockets[0].getsockname()[1]
    fds = len(os.listdir("/dev/fd")) + 2  # and one adb stream's two ends, which may be closing yet
    try:
        await device.start()
        device.lazy = True
        check(len(launches()) == 1 and "--no-activity" in launches()[0], "the run's own start has no activity until the flow needs one")
        await call("deviceInfo")
        first = device.proc.pid
        check(await shell(port, "am force-stop " + PKG) == ("", 0) and not device.proc, "stopApp ends the process")

        check(await shell(port, "input keyevent 3") == ("", 0) and await shell(port, "input keyevent 4") == ("", 0),
              "Home and Back after stopApp do nothing, and do not fail")
        screen = await call("viewHierarchy")
        check(b"<hierarchy" in screen and screen[1] == len(screen) - 2 if isinstance(screen, bytes) else False,
              f"the screen after stopApp is empty: {screen!r}")
        check(await call("deviceInfo") == b"deviceInfo", "and has the size it had")
        check("App stopped" in str(await call("tap")), "a tap after stopApp still says that the app is stopped")
        check(len(launches()) == 1, "none of them starts the app")

        link = VIEW + "\"example://notes/1?a=1&b=it's x;y\""
        out, status = await shell(port, link)
        check(status == 0 and out.startswith("Starting: Intent"), f"openLink after stopApp starts the app: {status} {out!r}")
        check(len(launches()) == 2 and "--no-activity" in launches()[-1] and device.proc is not None and device.proc.pid != first,
              "in a new process, started with no activity")
        check(device.ran == ("shell,v2,raw:" + link,), f"which runs the CLI's line, unchanged: {device.ran}")
        check(await call("viewHierarchy") == b"viewHierarchy", "and has a driver")

        await shell(port, f"pm revoke {PKG} android.permission.CAMERA")
        await shell(port, "am force-stop " + PKG)
        out, status = await shell(port, f"am start -n {PKG}/.Main")
        check(status == 0 and "-android.permission.CAMERA" in launches()[-1],
              "am start -n starts it too, with the permissions the flow set")

        await shell(port, "pm clear " + PKG)
        out, status = await shell(port, VIEW + '"other://x"')
        check(status == 1 and "unable to resolve" in out, f"a link nothing takes fails with am's words: {status} {out!r}")
        check(not device.proc, "and leaves the app stopped")
        out, status = await shell(port, "input keyevent 4")
        check(status == 1 and "unable to resolve" in out, f"the next shell line that needs the app fails with them: {status} {out!r}")
        said = await call("viewHierarchy")
        check("unable to resolve" in str(said), f"which the next call says too, for a CLI that ignored the status: {said!r}")

        out, status = await shell(port, VIEW + '"crash://x"')
        check(status == 1 and "FAILED" in out and not device.proc, f"an app that dies at the link fails it: {status} {out!r}")
        await call("launchApp")
        check(bool(device.proc) and "--no-activity" in launches()[-1] and device.calls[-1] == ("launchApp", device.proc.pid),
              f"launchApp starts a process with no activity, and the driver's call starts the only one: {launches()[-1]!r} {device.calls[-1:]}")
        device.proc.kill()
        await device.proc.wait()
        said = await call("viewHierarchy")
        check("App stopped" in str(said), f"after a crash the screen is not an empty one: {said!r}")
        for sig, how in ((signal.SIGUSR2, "exits by itself with status 0"), (signal.SIGUSR1, "ends as its last activity finished")):
            await call("launchApp")
            await call("deviceInfo")
            device.proc.send_signal(sig)
            await device.proc.wait()
            said = await call("viewHierarchy")
            home, status = await shell(port, "input keyevent 3")
            if sig == signal.SIGUSR2:
                check("App stopped" in str(said) and status == 1 and "App stopped" in home,
                      f"nor after the app {how}: {said!r} {status} {home!r}")
            else:
                check(isinstance(said, bytes) and b"<hierarchy" in said and (home, status) == ("", 0),
                      f"after the app {how} it is: {said!r} {status} {home!r}")
        for sig, how, left in ((signal.SIGUSR1, "leaves", True), (signal.SIGUSR2, "exits by itself", False)):
            await call("launchApp")
            await call("deviceInfo")
            device.channel.dies = sig
            said = await call("viewHierarchy")
            check(isinstance(said, bytes) and b"<hierarchy" in said if left else "Socket closed" in str(said),
                  f"a call that finds the process ending as the app {how}: {said!r}")
        await device.stop()

        # An app that restarts its own process: the worker says so and ends, and this proxy starts the app again.
        out = io.StringIO()

        async def restarting(method):
            """A call that finds the app's process ending as the app restarts itself: its answer, and the process and launches before."""
            first, count = device.proc.pid, len(launches())
            device.channel.dies = signal.SIGALRM
            with contextlib.redirect_stdout(out):
                return await call(method), first, count
        maestro.ENDING = 30  # a busy machine is slow to end the stand-in; the wait ends with the process
        await device.start(activity=True)
        await call("deviceInfo")
        said, first, count = await restarting("screenshot")
        check(said == b"screenshot" and device.proc.pid != first and device.calls[-1] == ("screenshot", device.proc.pid)
              and len(launches()) == count + 1 and "--no-activity" not in launches()[-1],
              f"a read that finds the app restarting is answered by the new process, started at the launcher activity: {said!r} {device.calls[-1:]}")
        said, first, count = await restarting("tap")
        check("Socket closed" in str(said) and device.proc and device.proc.pid != first and len(launches()) == count + 1
              and (("tap", first) not in device.calls),
              f"a tap that finds it fails, as its result is not known, and the app is running again: {said!r}")
        check(await call("tap") == b"tap" and device.calls[-1] == ("tap", device.proc.pid), "and the next call reaches the new process")
        said, first, count = await restarting("viewHierarchy")
        check(said == b"viewHierarchy" and len(launches()) == count + 1, f"a third restart is started too: {said!r}")
        said, first, count = await restarting("screenshot")
        check("Socket closed" in str(said) and not device.proc and len(launches()) == count
              and "restarted 3 times within 60 s" in out.getvalue(),
              f"a fourth within a minute is a loop: the app stays stopped, and the run says so: {said!r} {out.getvalue()!r}")
        check("App stopped" in str(await call("tap")), "and what the flow does next says that it is stopped")
        await shell(port, "am force-stop " + PKG)
        await call("launchApp")
        said, first, count = await restarting("deviceInfo")
        check(said == b"deviceInfo" and device.proc.pid != first and len(launches()) == count + 1,
              f"stopApp starts the count again: {said!r}")
        # The very first deviceInfo of a run may be the call that finds the restart: its retried answer is the size kept.
        await shell(port, "am force-stop " + PKG)
        device.size = b""
        await call("launchApp")
        said, first, count = await restarting("deviceInfo")
        await shell(port, "am force-stop " + PKG)
        check(said == b"deviceInfo" and await call("deviceInfo") == b"deviceInfo",
              f"a first deviceInfo that finds the restart is answered, and kept for the empty screen after stopApp: {said!r} {device.size!r}")
        # The new process restarts again before it is up: that restart is started again too, within the same limit.
        await device.stop()
        device.restarts, device.restarted, device.left = [], True, False
        (tmp / "early").write_text("1")
        count = len(launches())
        with contextlib.redirect_stdout(out):
            await device.relaunch()
        check(bool(device.proc) and len(launches()) == count + 2 and len(device.restarts) == 2,
              f"a replacement that restarts before it is up is started again: {len(launches()) - count} launches, {len(device.restarts)} counted")
        await device.stop()
        device.restarts, device.restarted, device.left = [], True, False
        (tmp / "early").write_text("9")
        count = len(launches())
        out.truncate(0)
        out.seek(0)
        with contextlib.redirect_stdout(out):
            await device.relaunch()
        check(not device.proc and len(launches()) == count + 3 and "restarted 3 times within 60 s" in out.getvalue(),
              f"and a worker that always does stops at the limit: {len(launches()) - count} launches, {out.getvalue()!r}")
        (tmp / "early").write_text("0")
        (tmp / "dead").write_text("")
        device.restarts, device.restarted, device.left = [], True, False
        count = len(launches())
        out.truncate(0)
        out.seek(0)
        with contextlib.redirect_stdout(out):
            await device.relaunch()
        check(not device.proc and len(launches()) == count + 1 and "did not start again" in out.getvalue(),
              f"a startup that fails for another reason is tried once: {len(launches()) - count} launches, {out.getvalue()!r}")
        (tmp / "dead").unlink()
        maestro.ENDING = 0.3
        await device.start(activity=True)
        device.channel.dies = signal.SIGCONT  # the call fails and the process is still the same one
        first, calls = device.proc.pid, len(device.calls)
        said = await call("viewHierarchy")
        check("Socket closed" in str(said) and device.proc.pid == first and len(device.calls) == calls,
              f"a call that fails with the same process still there is not asked again: {said!r}")
        maestro.ENDING = 3
        await device.stop()
        arguments = b"\n\x0f" + PKG.encode() + b"\x12\x0a\n\x03who\x12\x03you"
        for request, before, monkey, how in (
                (None, (), False, "launchApp first in the flow uses the run's own process, which the driver's call gives its activity"),
                (arguments, ("deviceInfo", "isWindowUpdating", "addMedia"), False, "with arguments too, after the calls the CLI makes before a flow"),
                (arguments, ("viewHierarchy",), True, "but a call that needs a screen starts the launcher activity first (a flow with no launchApp)"),
                (arguments, ("tap",), True, "and so does a tap")):
            await device.start()
            device.lazy = True
            pid, count, ran = device.proc.pid, len(launches()), len(device.ran)
            for method in before:
                await call(method)
            said = await (call("launchApp", request) if request else call("launchApp"))
            started = any("monkey" in r for r in device.ran[ran:])
            check(said == b"launchApp" and device.proc.pid == pid and len(launches()) == count and started == monkey,
                  f"{how}: {said!r} {launches()[count:]} {device.ran[ran:]}")
            await device.stop()
        # A flow with no launchApp that begins with something other than a screen call.
        LAUNCHER = f"shell,v2,raw:monkey -p {PKG} -c android.intent.category.LAUNCHER 1"
        for line, starts, how in (("input swipe 10 10 20 20", True, "a gesture (Maestro sends swipe, scroll and back as `input`)"),
                                  ("am broadcast -a x.Y", True, "a broadcast"),
                                  ("am start -n " + PKG + "/.Main", False, "am start, the flow's own start,"),
                                  ("monkey -p " + PKG + " 1", False, "monkey, another one,"),
                                  ("am force-stop " + PKG, False, "stopApp")):
            await device.start()
            device.lazy = True
            ran = len(device.ran)
            await shell(port, line)
            check(starts and device.ran[ran:ran + 1] == (LAUNCHER,) and device.ran[-1].endswith(line) or not starts and LAUNCHER not in device.ran[ran:],
                  f"{how} first in the flow {'starts' if starts else 'does not start'} the launcher activity, before it: {device.ran[ran:]}")
            ran = len(device.ran)
            await call("viewHierarchy")
            check(LAUNCHER not in device.ran[ran:] and not device.lazy, "and the next call starts nothing more")
            await device.stop()
        await device.start()
        device.lazy = True
        ran = len(device.ran)
        await shell(port, "am force-stop com.other.app")
        for method in ("enableMockLocationProviders", "setLocation"):
            await call(method)
        check(device.lazy and LAUNCHER not in device.ran[ran:], f"another app's stop, or a location, needs no screen: {device.ran[ran:]}")
        await call("viewHierarchy")
        check(device.ran[-2:] == (LAUNCHER, "shell,v2,raw:apksim settle 3000"),
              f"the app starts for what does, after them, and its first screen is waited for: {device.ran[ran:]}")
        await device.stop()
        for first in ("a gesture", "a read"):  # and the app restarts itself as its first screen comes up
            device.restarts, device.restarts_at = [], "apksim settle"
            await device.start()
            device.lazy = True
            pid, count = device.proc.pid, len(launches())
            if first == "a read":
                done = await call("viewHierarchy") == b"viewHierarchy"
            else:
                done = (await shell(port, "input swipe 10 10 20 20"))[1] == 0 and device.ran[-1].endswith("input swipe 10 10 20 20")
            check(done and device.proc and device.proc.pid != pid and len(launches()) == count + 1 and "--no-activity" not in launches()[-1],
                  f"{first} first in the flow, whose app restarts itself as it comes up, is for the new process: {launches()[count:]}")
            await device.stop()
        for nolauncher, nohome, how in ((True, False, "a home activity when there is no launcher one"),
                                        (True, True, "nothing, and says so, when there is neither")):
            device.nolauncher, device.nohome = nolauncher, nohome
            await device.start()
            device.lazy = True
            ran, out = len(device.ran), io.StringIO()
            with contextlib.redirect_stdout(out):
                await shell(port, "input swipe 10 10 20 20")
            ran = device.ran[ran:]
            check(any("category.HOME" in r and f"-p {PKG}" in r for r in ran) and ran[-1].endswith("input swipe 10 10 20 20")
                  and ("no activity to start" in out.getvalue()) == nohome,
                  f"a first gesture starts {how}: {ran} {out.getvalue()!r}")
            await device.stop()
        device.nolauncher = device.nohome = False
        # The device's system properties (issue 1627): a file that each process of the run is given. The first one writes the
        # --prop values there and each setprop rewrites it (SysProps.java, checked by prop-check.py); here the test does.
        file = tmp / "system-properties"
        check("App stopped" in (await shell(port, "setprop debug.early 1"))[0],
              "setprop needs the run's first process, whose launch options it must not hide")
        device.props = ["debug.first=a b", "debug.url=http://127.0.0.1:8080/?a=1&b=2"]
        await device.start()
        wanted = f"--prop debug.first=a b --prop debug.url=http://127.0.0.1:8080/?a=1&b=2 --jvm -Dapksim.propsFile={file} "
        check(wanted in launches()[-1], f"the first process gets the --prop options and the file: {launches()[-1]!r}")
        file.write_text("debug.first=a b\0debug.live=x=y\nz\0ro.once=1\0")
        ran = len(device.ran)
        await shell(port, "setprop debug.live 'it runs'")
        check(device.ran[ran:] == ("shell,v2,raw:setprop debug.live 'it runs'",), "a running app's setprop is its adb shell's, unchanged")
        await shell(port, "am force-stop " + PKG)
        check(await shell(port, "getprop debug.live") == ("x=y\nz\n", 0), "getprop after stopApp reads what the app's process left")
        check(await shell(port, "getprop debug.unknown") == ("\n", 0), "a debug. one that nobody set is empty")
        for line, wants in (("getprop debug.live other", "x=y\nz"), ("getprop ro.once other", "1"), ("getprop debug.unknown other", "other"),
                            ("getprop log.tag.Unknown 'a  \"b\"; c'", 'a  "b"; c'), ("getprop debug.unknown ';'", ";"),
                            ('getprop debug.unknown "it\'s \\$5"', "it's $5"), ("getprop debug.unknown two\\ words", "two words"),
                            ("getprop debug.unknown ''", "")):
            check(await shell(port, line) == (wants + "\n", 0), f"{line}: the value, else the default as the shell reads it")
        for line in ("getprop ro.product.model", "getprop ro.product.model other"):
            check((await shell(port, line))[1] == 1, f"{line}: apksim may give it a value, so it still needs the app")
        for line in ("getprop debug.unknown ;", "getprop debug.unknown &", "getprop debug.unknown; id", "getprop debug.unknown a;id", "getprop debug.unknown a|id",
                     "getprop debug.unknown a&&id", "getprop debug.unknown >/sdcard/x", "getprop debug.unknown a\nid", "getprop debug.unknown 'open", "getprop debug.unknown a b"):
            check("App stopped" in (await shell(port, line))[0], f"{line!r} needs a shell, so the app")
        check(await shell(port, "setprop debug.stopped \"it's \\\"1\\\" & 2\"") == ("", 0) and await shell(port, "getprop debug.stopped") == ("it's \"1\" & 2\n", 0),
              "setprop after stopApp sets one, read as a shell reads the line")
        check(await shell(port, "setprop debug.first ''") == ("", 0) and "debug.first" not in file.read_text() and await shell(port, "getprop debug.first") == ("\n", 0),
              "and an empty value clears one")
        before = file.read_text()
        for bad, why in (("debug..x 1", "not a property name"), (".x 1", "not a property name"), ("a/b 1", "not a property name"), ("debug.x " + "é" * 46, "longer than 91 bytes"),
                         ("ro.x 1", "ro. property")):
            out, status = await shell(port, "setprop " + bad)
            check(status == 1 and why in out, f"setprop {bad[:20]} is refused: {out!r}")
        for other in ("setprop debug.x ;", "setprop debug.x &", "setprop debug.x 1; id", "setprop debug.x 1 2", "setprop debug.x", "setprop debug.x 'open", "setprop debug.x 1 > /sdcard/x"):
            check("App stopped" in (await shell(port, other))[0], f"{other!r} needs a shell, so the app")
        check(file.read_text() == before, "none of which changes the file")
        await shell(port, "pm clear " + PKG)
        check(file.read_text() == before, "nor does pm clear: the properties are the device's")
        await call("launchApp")
        check(wanted in launches()[-1] and file.read_text() == before == "debug.live=x=y\nz\0ro.once=1\0debug.stopped=it's \"1\" & 2\0",
              f"the next process starts from the file: {launches()[-1]!r} {file.read_text()!r}")
        await device.stop()
        file.unlink()
        file.symlink_to(tmp / "secret")
        (tmp / "secret").write_text("debug.secret=1\0")
        check("App stopped" in (await shell(port, "getprop debug.secret"))[0] and "App stopped" in (await shell(port, "setprop debug.secret 2"))[0]
              and (tmp / "secret").read_text() == "debug.secret=1\0", "a link the app put in its place is not followed")
        file.unlink()
        device.props = []
        passed = log.getvalue()
        check(passed.count(b"a line of the app's log\n") == 20000 and b"\n[apksim] exit 0: the last activity, a.Main, finished\n" in passed,
              f"the app's own log is passed on, whole ({len(passed)} bytes)")
        check(getattr(device, "log", None) is None and len(os.listdir("/dev/fd")) <= fds, "no pipe of an ended process is left open")
    finally:
        await device.stop()
        server.close()


with tempfile.TemporaryDirectory(prefix="maestro-link-check-") as folder:
    asyncio.run(run(Path(folder).resolve()))
print("maestro link check: " + ("ok" if not bad else f"{bad} failed"))
raise SystemExit(1 if bad else 0)
