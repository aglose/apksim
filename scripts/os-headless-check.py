#!/usr/bin/env python3
"""`apksim os --headless` (HeadlessShell.java): the test app and the peer fixture on one device with no window.

    scripts/os-headless-check.py [--engine art] [LAUNCHER APP_APK PEER_APK]

Only the shell's control port is used, as a client would: opening, leaving and closing apps, a result that comes back
across apps, Back from an app another one opened, a service bound in an app that is not running, and an app that ends
with a request open. scripts/crossapp-check.py checks the apps' side of the protocol."""
import pathlib
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = "build/outputs/apk/debug"
ENGINE = sys.argv[1:3] if sys.argv[1:3] == ["--engine", "art"] else []
ARGS = sys.argv[1 + len(ENGINE):]
LAUNCHER, APP, PEER = ARGS[:3] if len(ARGS) > 2 else (
    str(ROOT / "apksim"), str(ROOT / f"testapks/composeapp/app/{OUT}/app-debug.apk"), str(ROOT / f"testapks/composeapp/peer/{OUT}/peer-debug.apk"))
A, B = pathlib.Path(APP).stem, pathlib.Path(PEER).stem
failed = 0


def check(what, right, got=""):
    global failed
    failed += not right
    print(("ok   " if right else "FAIL ") + what + ("" if right else f": {got}"), flush=True)


class Shell:
    def __init__(self, *args, connect=True):
        self.process = subprocess.Popen([LAUNCHER, "os", *ENGINE, "--headless", *(() if args[0].startswith("--") else ("--control", "auto")), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.log = []
        for line in self.process.stdout:
            self.log.append(line)
            if m := re.search(r"control port (\d+)", line):
                self.port = int(m[1])
                break
        else:
            raise SystemExit("the shell did not start: " + "".join(self.log))
        threading.Thread(target=lambda: self.log.extend(self.process.stdout), daemon=True).start()
        self.lines = self.connect() if connect else None

    def connect(self):
        return socket.create_connection(("127.0.0.1", self.port), 240).makefile("rw", encoding="utf-8", newline="\n")

    def __call__(self, command, lines=None):
        lines = lines or self.lines
        lines.write(command + "\n")
        lines.flush()
        return lines.readline().rstrip("\n")

    def front(self):
        return re.search(r"front=(\S+)", self("state"))[1]

    def app(self, name):
        return re.search(rf"[=,]{re.escape(name)}:(\w+):(\d+)", self("state")).groups()

    def until(self, what, test, seconds=30):
        end = time.time() + seconds
        while not (right := test()) and time.time() < end:
            time.sleep(0.2)
        check(what, right, "" if right else (self("state"), self("nodes")[:800], "".join(self.log[-5:])))


def token():
    """With a token the port answers nobody without it. No app is started: client-check.sh drives one with a token."""
    with tempfile.TemporaryDirectory() as d:
        file = pathlib.Path(d, "token")
        file.write_text("0123456789abcdef0123")
        shell = Shell("--control-token-file", str(file), APP, connect=False)
        try:
            check("a token: a command first is refused", "wants `auth TOKEN`" in shell("state", shell.connect()))
            check("a wrong one too", "wants `auth TOKEN`" in shell("auth 0123456789abcdef0124", shell.connect()))
            lines = shell.connect()
            check("the right one is not", shell("auth 0123456789abcdef0123", lines) == "ok" and shell("state", lines).startswith("mode=home"))
        finally:
            shell.process.terminate()
            shell.process.wait(20)


def feeds(shell):
    """One log and one feed of raw frames, over the other app coming to the front and an app that restarts its process."""
    with tempfile.TemporaryDirectory() as d:
        log, frames = shell.connect(), shell.connect()
        check("logwatch and framewatch", shell("logwatch", log) == "ok logwatch" and shell(f"framewatch {d}/screen", frames) == "ok framewatch")
        lines, sizes, numbers = [], [], []
        threading.Thread(target=lambda: lines.extend(iter(log.readline, "")), daemon=True).start()

        def follow():
            for line in iter(frames.readline, ""):
                w = line.split()
                if w[0] == "s":
                    sizes.append(pathlib.Path(w[5]).exists())
                else:
                    numbers.append(int(w[1]))
                    frames.write(f"r {w[1]}\n")  # done with: else it stops after four
                    frames.flush()

        threading.Thread(target=follow, daemon=True).start()
        for name in (B, A):
            seen = len(sizes)
            shell(f"open {name}")
            shell.until(f"frames of {name}", lambda: len(sizes) > seen and sizes[-1] and numbers)
        shell("settle")
        seen, newest = len(sizes), numbers[-1]
        port = shell.app(A)[1]
        shell(f"app {A} open apksim://exit?kind=restart")
        shell.until("an app that restarts its process: frames of the next one", lambda: len(sizes) > seen and numbers[-1] > newest, 60)
        check("on the same port, numbered on", shell.app(A)[1] == port and numbers == sorted(set(numbers)), numbers[-5:])
        logged = len(lines)
        shell(f"app {A} open apksim://exit?kind=nothing")
        shell.until("and its log", lambda: any("exit: unknown kind nothing" in x for x in lines[logged:]))


def frames(shell):
    """The ART engine has no logwatch and no framewatch, so its JPEG frames are followed, over the same changes."""
    check("logwatch and framewatch are refused", all("not supported by the art engine" in shell(c) for c in ("logwatch", "framewatch /tmp/x")))
    with socket.create_connection(("127.0.0.1", shell.port), 240) as s:
        stream, seen = s.makefile("rwb"), []
        stream.write(b"stream\n")
        stream.flush()
        check("stream", stream.readline() == b"ok stream\n")

        def follow():
            while len(head := stream.read(4)) == 4:
                seen.append(stream.read(int.from_bytes(head, "big")))

        threading.Thread(target=follow, daemon=True).start()
        for name in (B, A):
            count = len(seen)
            shell(f"open {name}")
            shell.until(f"frames of {name}", lambda: len(seen) > count)
        shell("settle")
        count, port = len(seen), shell.app(A)[1]
        shell(f"app {A} open apksim://exit?kind=restart")
        shell.until("an app that restarts itself: more frames, on the same port", lambda: len(seen) > count and shell.app(A)[1] == port, 60)
        s.shutdown(socket.SHUT_RDWR)


def main():
    token()
    shell = Shell(APP, PEER, "--", "--data-slots", "oshl")
    try:
        check("home first, and nothing runs", shell("state") == f"mode=home front=- apps={A}:stopped:0:0,{B}:stopped:0:0 shade=closed", shell("state"))
        check("a command with no app in front", "no app is in front" in shell("nodes"))
        check("checked: refused in the same words", shell("checked nodes").startswith("failed error:") and shell("checked open nobody").startswith("failed error:"))
        watch = shell.connect()
        states = [shell("watch", watch)]
        threading.Thread(target=lambda: states.extend(iter(watch.readline, "")), daemon=True).start()

        check("open", shell(f"open {A}") == "ok")
        check("a command for an app waits until it is up", shell("checked settle").startswith("ok"))
        said = shell(f"checked app {A} tap-text nothing shows this")
        check("checked app: the app's own word on whether it failed", said.startswith("failed ") and shell(f"checked app {A} activity").startswith("ok "), said)
        # `open` is the shell's: the app's own goes through `app`.
        check("app NAME COMMAND", not shell(f"app {A} open apksim://crossapp").startswith("error"))
        shell("settle")
        check("the other app is not started for it", shell.app(B)[0] == "stopped", shell("state"))
        shell.until("the other app is installed", lambda: "peer installed: yes, at the app's start: yes" in shell("nodes"))

        shell("tap-text Ask the peer")
        shell.until("an intent for the other app opens it", lambda: shell.front() == B)
        shell("settle")
        shell.until("with the intent's question", lambda: "question: six times seven?" in shell("nodes"))
        check("the first app is behind it", shell.app(A)[0] == "background", shell("state"))
        shell("tap-text Answer")
        shell.until("the answer brings the first app back", lambda: shell.front() == A)
        shell.until("with the answer", lambda: "answer: ok, 42 from dev.apksim.peer" in shell("nodes"))

        shell("tap-text Ask the peer")
        shell.until("asked again", lambda: shell.front() == B)
        shell("settle")
        shell("back")
        shell.until("Back returns to the app that asked", lambda: shell.front() == A)
        shell.until("which hears that it was cancelled", lambda: "answer: cancelled" in shell("nodes"))

        shell("home")
        check("home", shell.front() == "-" and shell.app(A)[0] == "background", shell("state"))
        shell("open 1")
        check("open N", shell.front() == B, shell("state"))
        shell("settle")
        shell("home")
        shell(f"open {B}")
        while "hidden=none" not in shell("sysbars"):
            time.sleep(0.02)
        shell("back")
        check("Back right after it came to the front: home, once it answers", shell.front() == "-", shell("state"))
        shell(f"open {B}")
        shell(f"close {B}")
        shell.until("close", lambda: shell.app(B) == ("stopped", "0") and shell.front() == "-")
        shell(f"open {A}")
        shell("settle")
        if not ENGINE:  # an app on the ART engine reaches activities and receivers of another one only
            shell("tap-text Bind the service")
            shell.until("binding a service starts its app in the background", lambda: shell.app(B)[0] == "background" and shell.front() == A, 60)
            shell.until("and it is connected", lambda: "service: connected" in shell("nodes"), 60)
            shell(f"close {B}")
            shell.until("the binding app hears of its end", lambda: "peer died: yes" in shell("nodes"))
            shell("swipe 411 1500 411 500")
            shell("settle")
            shell("tap-text Use its provider")
            shell.until("a provider's app is started for a query", lambda: shell.app(B)[0] == "background" and re.search("provider: [^\"]*edited by the test app", shell("nodes")), 60)
        shell(f"start {B}")
        shell.until("start: behind the app in front", lambda: shell.app(B)[0] == "background" and shell.front() == A, 60)
        check("start: a running app stays as it is", shell(f"start {B}") == "ok" and shell.app(B)[0] == "background", shell("state"))
        if ENGINE:
            shell("swipe 411 1500 411 500")
            shell("settle")
        shell("tap-text Ping the peer")
        if ENGINE:  # the answer would need the provider of the app that asks
            shell.until("a broadcast there", lambda: any(x.startswith(B) and " system broadcast " in x for x in shell.log))
        else:
            shell.until("a broadcast there and one back", lambda: "broadcast: pong" in shell("nodes"))
        check("watch: each state, as it changed", len(states) > 8 and states[0].startswith("mode=home") and any(f"front={B}" in s for s in states), states)
        frames(shell) if ENGINE else feeds(shell)
        with socket.create_connection(("127.0.0.1", shell.port), 10) as s:
            s.sendall(b"POST / HTTP/1.1\r\n\r\nquit\n")
            check("a page's request is not a command", s.recv(100) == b"" and shell("state") != "")
        ports = [int(shell.app(A)[1])]
        shell("quit")
        shell.process.wait(20)
        time.sleep(0.5)
        gone = []
        for port in ports:
            with socket.socket() as s:
                gone.append(s.connect_ex(("127.0.0.1", port)) != 0)
        check("quit ends the apps", all(gone))
    finally:
        if shell.process.poll() is None:
            shell.process.terminate()
    print("os-headless-check:", "ok" if not failed else f"{failed} failed")
    return failed != 0


if __name__ == "__main__":
    sys.exit(main())
