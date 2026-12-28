#!/usr/bin/env python3
"""An app's other processes on the ART engine (docs/internals/app-processes.md, "The ART engine").

Runs scripts/app-processes-check.sh, which the default engine must pass too, on ART. Then the fixture's Deep and
DeepBinder screens, that no process is left however the app ends, that the endpoint answers nobody without its key, and
that an app without android:process gets none of it.
Usage: art-processes-check.py [quick]     (quick: without app-processes-check.sh, about a minute less)
"""

from contextlib import ExitStack
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "testapks/process-fixture/process-fixture.apk"
PLAIN = ROOT / "testapks/focus-fixture/focus-fixture.apk"
CMD = [str(ROOT / "apksim"), "--engine", "art", "--headless", "--no-defaults"]
STARTED = re.compile(r"process (\S+) started, pid (\d+),")
SLOT = "artprocesscheck"
failures = 0


def report(name, ok, detail=""):
    global failures
    failures += not ok
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f": {detail}"), flush=True)


def alive(pid):
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(state) and not state.startswith("Z")


def until(condition, seconds):
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            return False
        time.sleep(0.05)
    return True


class App:
    def __init__(self, tmp, *options, apk=FIXTURE, env=None):
        self.path = tmp / f"{time.monotonic_ns()}.log"
        # Keep the launch files of killed processes separate from every other run's.
        env = dict(os.environ, APKSIM_LOGCAT="1", **(env or {}))
        env["JAVA_TOOL_OPTIONS"] = env.get("JAVA_TOOL_OPTIONS", "") + f' "-Djava.io.tmpdir={tmp}"'
        with self.path.open("wb") as out:
            self.process = subprocess.Popen([*CMD, *map(str, options), str(apk)], stdout=out, stderr=subprocess.STDOUT,
                                            env=env)
        cleanup.callback(self.end)

    def log(self):
        return self.path.read_text(errors="replace")

    def says(self, text, seconds=60):
        return until(lambda: text in self.log() or self.process.poll() is not None, seconds) and text in self.log()

    def others(self):
        return [int(pid) for _, pid in STARTED.findall(self.log())]

    def jvm(self):
        """The launcher execs the JVM: its pid is the launcher's."""
        return self.process.pid

    def quit(self):
        port = re.search(r"control port (\d+)", self.log()).group(1)
        subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, "quit"], stdout=subprocess.DEVNULL, check=True)
        self.process.wait(30)

    def end(self, how=signal.SIGTERM):
        if self.process.poll() is None:
            self.process.send_signal(how)
        try:
            self.process.wait(20)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()


def children(pid):
    """The app's other processes: not what the launcher itself runs before it becomes the JVM."""
    out = subprocess.run(["ps", "-ax", "-o", "pid=,ppid=,comm="], capture_output=True, text=True).stdout
    rows = (line.split(None, 2) for line in out.splitlines())
    return [int(row[0]) for row in rows if len(row) == 3 and int(row[1]) == pid and Path(row[2]).name == "java"]


def listening(pid):
    """The TCP ports PID listens on, with their addresses."""
    out = subprocess.run(["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout
    return re.findall(r"TCP (\S+):(\d+) \(LISTEN\)", out)


def screens(tmp):
    for screen, launches in ("Deep", 2), ("DeepBinder", 1):
        for launch in range(launches):
            app = App(tmp, "--processes", "declared", "--control", "auto", "--data-slots", SLOT, *(["--fresh"] if launch == 0 else []), "--activity", "." + screen)
            app.says("Processes: DONE", 200)
            log = app.log()
            done = re.search(r"Processes: DONE (\d+)/(\d+)", log)
            bad = re.findall(r"Processes: (FAIL.*)", log)
            report(f"{screen}, launch {launch + 1}: {done.group(0)[11:] if done else 'not done'}",
                   done and done.group(1) == done.group(2) and int(done.group(1)) > 0, bad or log[-3000:])
            if launch:
                report("rows both processes wrote are kept for the next launch", "KEPT here there" in log, re.findall("KEPT.*", log))
            app.quit()
            app.end()


def ends(tmp):
    """However the app's default process ends, its others do."""
    def check(name, end, *options):
        app = App(tmp, "--processes", "declared", "--no-network", *options, "--activity", ".Deep")
        app.says("PASS and the process goes on")
        others = app.others()
        end(app)
        app.process.wait(60)
        ok = until(lambda: not any(map(alive, others)), 10)
        report(f"no process is left after {name}", others and ok, f"{others}, {app.log()[-1500:]}")

    check("quit", App.quit, "--control", "auto")
    check("SIGTERM", lambda app: app.process.terminate())
    check("kill -9 of the default process", lambda app: app.process.kill())
    check("the app's crash", lambda app: None, "--ez", "crash", "true")
    check("--timeout", lambda app: None, "--timeout", "8")
    # While the other JVM starts, before it has connected: at different points of that.
    for delay in 0, 0.03, 0.08:
        app = App(tmp, "--processes", "declared", "--no-network", "--activity", ".Deep")
        started = until(lambda: children(app.jvm()), 40)
        time.sleep(delay)
        pids = children(app.jvm())
        app.process.kill()
        app.process.wait()
        report(f"nor after kill -9 {int(delay * 1000)} ms into another's start", started and pids and until(lambda: not any(map(alive, pids)), 15), pids)
    secrets = list(tmp.glob("apksim-art-proc-*"))
    report("no launch files left after killing the parent", not secrets, secrets)


def offline(tmp):
    har = tmp / "empty.har"
    har.write_text('{"log":{"entries":[]}}')
    for options in (["--no-network"], ["--network", "replay", har]):
        app = App(tmp, "--processes", "declared", *options, "--activity", ".DeepBinder")
        app.says("Processes: DONE", 120)
        done = re.search(r"Processes: DONE (\d+)/(\d+)", app.log())
        report(f"{options[0]}: nested Binder calls and pipes", done and done[1] == done[2] and int(done[1]), app.log()[-1500:])
        if sys.platform == "darwin" and shutil.which("lsof"):
            ports = [port for pid in [app.jvm(), *app.others()] if alive(pid) for port in listening(pid)]
            report("no TCP listeners for offline Binder", not ports, ports)
        app.end()


def endpoint(tmp):
    if not shutil.which("lsof"):
        print("NOT RUN the endpoint's checks: no lsof")
        return
    # Exercise the ordinary TCP endpoint too. The offline Mac sandbox uses no TCP endpoint.
    app = App(tmp, "--processes", "declared", "--activity", ".Deep")
    app.says("Processes: DONE", 200)
    ports = listening(app.jvm())
    for pid in app.others():
        if alive(pid):
            ports += listening(pid)
    report("the endpoints listen on the loopback address only",
           ports and all(address in ("127.0.0.1", "[::1]", "[::ffff:127.0.0.1]") for address, _ in ports), ports)
    refused = True
    for _, port in ports:
        for sent in b"", bytes(8) + b"\0\0\0\1" * 16, b"GET / HTTP/1.1\r\nHost: localhost\r\n\r\n" * 4:
            with socket.create_connection(("127.0.0.1", int(port)), timeout=15) as s:
                s.sendall(sent)
                if not sent:
                    s.shutdown(socket.SHUT_WR)
                try:
                    refused &= s.recv(64) == b""
                except ConnectionError:
                    pass
                except socket.timeout:
                    refused = False
    report("and close on whoever does not send the key first", refused)
    files = list(tmp.glob("apksim-art-proc-*"))
    report("no start file of a running process is still there", not files, files)
    app.end()


def costs_nothing(tmp):
    """An app that declares no other process, and one that does when nobody asked for them."""
    for name, apk, options in ("an app without android:process", PLAIN, ["--processes", "declared"]), ("a launch without the option", FIXTURE, []):
        app = App(tmp, "--no-network", *options, apk=apk, env={"JAVA_TOOL_OPTIONS": "-Xlog:class+load"})
        app.says("first-frame")
        time.sleep(1)
        classes = re.findall(r"dev\.apksim\.(?:art\.)?(?:BinderLink|ArtBinders|ArtProcesses|ProcessFiles)\S*", app.log())
        report(f"{name} loads no class for them", "[class,load]" in app.log() and not classes, sorted(set(classes)))
        # The sandbox denies attaching a debugger and writing a log outside the scratch folder.
        app.process.send_signal(signal.SIGQUIT)
        app.says("JNI global refs", 8)
        jstack = app.log()
        threads = re.findall(r'^"([^"]+)"', jstack, re.M)
        report("has no thread", len(threads) > 5 and not [t for t in threads if re.match("apksim-(binder|to-|process|calls)", t)], threads)
        report("and no port", not shutil.which("lsof") or not listening(app.jvm()), listening(app.jvm()))
        report("nor another process", not children(app.jvm()), children(app.jvm()))
        app.end()


if __name__ == "__main__":
    (ROOT / "work/tmp").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "work/tmp", prefix="art-processes-") as folder, ExitStack() as cleanup:
        tmp = Path(folder)
        if sys.argv[1:] != ["quick"]:
            launcher = tmp / "art"
            launcher.write_text(f'#!/bin/bash\nexec "{ROOT}/apksim" --engine art "$@"\n')
            launcher.chmod(0o755)
            same = subprocess.run([ROOT / "scripts/app-processes-check.sh"], env=dict(os.environ, APKSIM=str(launcher)))
            report("app-processes-check.sh", same.returncode == 0, "see above")
        screens(tmp)
        ends(tmp)
        offline(tmp)
        endpoint(tmp)
        costs_nothing(tmp)
    print("art-processes-check: " + ("FAILED" if failures else "ALL PASSED"))
    sys.exit(failures != 0)
