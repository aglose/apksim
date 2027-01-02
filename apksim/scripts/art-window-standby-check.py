#!/usr/bin/env python3
"""Warm launches with a window for `--engine art`, on a display of their own (Linux: Xvfb and xdotool).

Usage: art-window-standby-check.py
On a Mac, run it in a Linux container: art-window-standby-check.py --docker. It copies this checkout into one, builds
the engine there and runs this check, so nothing appears on this screen. It says nothing about AppKit, which is why a
Mac's windowed launches stay cold unless APKSIM_ART_WINDOW_STANDBY=1 (docs/internals/launch.md, "ART standbys").
"""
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

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk"
IMAGE = "apksim-art-xvfb"
DOCKERFILE = """FROM ubuntu:24.04
RUN apt-get update -q && apt-get install -yq openjdk-21-jdk xvfb xdotool gcc libc6-dev python3 unzip >/dev/null
"""
IN_CONTAINER = r"""set -e
cp -R /src /opt/apksim && cd /opt/apksim && mkdir -p work/runtime
jdk="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
gcc -O2 -shared -fPIC -D_GNU_SOURCE -I"$jdk/include" -I"$jdk/include/linux" -o work/runtime/libstandby.so native/standby.c
gcc -O2 -w -D_GNU_SOURCE -o work/runtime/apksim-client native/apksim-client.c
scripts/build-art.sh 2>&1 | grep -v ^Note
exec python3 scripts/art-window-standby-check.py
"""


def check(condition, detail):
    if not condition:
        raise AssertionError(detail)


def in_docker():
    subprocess.run(["docker", "build", "-q", "-t", IMAGE, "-"], input=DOCKERFILE, text=True, check=True, stdout=subprocess.DEVNULL)
    (ROOT / "work").mkdir(exist_ok=True)
    # Under the checkout: a Mac's container engine may share only the home folder.
    with tempfile.TemporaryDirectory(prefix="art-window.", dir=ROOT / "work") as tmp:
        for name in ("apksim", "art", "scripts", "native", "runtime", *(f"testapks/{f}-fixture" for f in ("view", "keyboard", "platform"))):
            source, target = ROOT / name, Path(tmp, name)
            target.parent.mkdir(parents=True, exist_ok=True)
            if source.is_dir():
                shutil.copytree(source, target, symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "build", ".gradle"))
            else:
                shutil.copy2(source, target)
        return subprocess.run(["docker", "run", "--rm", "-v", f"{tmp}:/src:ro", IMAGE, "bash", "-c", IN_CONTAINER]).returncode


class Desktop:
    """An X server that only this check uses."""
    def __init__(self, number):
        self.name = f":{number}"
        self.process = subprocess.Popen(["Xvfb", self.name, "-screen", "0", "1400x1200x24"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            if Path(f"/tmp/.X11-unix/X{number}").exists():
                return
            time.sleep(0.05)
        raise AssertionError("Xvfb did not start")

    def do(self, *words):
        return subprocess.run(["xdotool", *map(str, words)], env=dict(os.environ, DISPLAY=self.name), capture_output=True, text=True).stdout.split()

    def windows(self, name="."):
        return self.do("search", "--onlyvisible", "--name", name)


class Launch:
    def __init__(self, env, desktop, *options, window=True):
        self.log = tempfile.TemporaryFile("w+")
        self.desktop = desktop
        self.process = subprocess.Popen([ROOT / "apksim", "--engine", "art", "--control", "auto", "--timeout", "100", *options, APK],
                                        env=dict(env, DISPLAY=desktop.name), stdout=self.log, stderr=self.log)
        self.window = None
        for _ in range(600):
            text = self.read()
            check(self.process.poll() is None, text)
            found = desktop.windows("keyboardfixture")
            if "first-frame" in text and "control port" in text and (found or not window):
                self.window = found[0] if found else None
                break
            time.sleep(0.02)
        else:
            raise AssertionError(self.read())
        self.cold = "cold launch" in self.read()
        self.ms = int(re.search(r"first-frame (\d+)", self.read())[1])
        self.socket = socket.create_connection(("127.0.0.1", int(re.search(r"control port (\d+)", self.read())[1])), 30)
        self.stream = self.socket.makefile("rw", encoding="utf-8")

    def read(self):
        return os.pread(self.log.fileno(), os.fstat(self.log.fileno()).st_size, 0).decode(errors="replace")

    def send(self, line):
        self.stream.write(line + "\n")
        self.stream.flush()
        return self.stream.readline().strip()

    def quit(self):
        check(self.send("quit") == "ok", "quit")
        check(self.process.wait(20) == 0, self.read())
        self.socket.close()
        check(not self.desktop.windows("keyboardfixture"), "the window outlived its launch")


class Standby:
    def __init__(self, env, desktop):
        self.env, self.desktop = env, desktop
        self.sock = Path(subprocess.run([ROOT / "work/runtime/apksim-client", "sock", f"{ROOT}:{env['APKSIM_HOME']}", "acd"], env=env,
                                        capture_output=True, text=True, check=True).stdout.strip())

    def ready(self):
        """Its PID, once it waits, with nothing on the screen."""
        pid, log = Path(f"{self.sock}.pid"), Path(f"{self.sock}.log")
        for _ in range(600):
            if self.sock.exists() and pid.exists() and log.exists() and "standby: ready" in log.read_text(errors="replace"):
                check(not self.desktop.windows(), "a waiting standby shows a window")
                return int(pid.read_text())
            time.sleep(0.05)
        raise AssertionError(log.read_text(errors="replace") if log.exists() else "no standby started")


def alive(pid):
    try:  # a container may have nobody to reap an orphan
        return ") Z " not in Path(f"/proc/{pid}/stat").read_text()
    except OSError:
        return False


def main():
    if "--docker" in sys.argv[1:]:
        sys.exit(in_docker())
    if sys.platform != "linux" or not shutil.which("Xvfb") or not shutil.which("xdotool"):
        sys.exit("needs Linux with Xvfb and xdotool, or --docker")
    first, second = Desktop(71), Desktop(72)
    with tempfile.TemporaryDirectory(prefix="aw.", dir="/tmp") as tmp:
        env = {k: v for k, v in os.environ.items() if not k.startswith("APKSIM_")}
        env.update(TMPDIR=tmp, APKSIM_HOME=tmp + "/state", APKSIM_NO_DEFAULTS="1", APKSIM_NO_PIN="1", APKSIM_STANDBY="1", APKSIM_COLD_WHY_LOG="1", LANG="C.UTF-8")
        standby = Standby(env, first)
        try:
            app = Launch(env, first)
            check(app.cold, "no standby could be waiting yet")
            geometry = first.do("getwindowgeometry", app.window)
            app.quit()
            print(f"ok   cold, first frame after {app.ms} ms", flush=True)

            pid = standby.ready()
            app = Launch(env, first)
            check(not app.cold and app.process.pid != pid and alive(pid), "the standby did not take the launch")
            check(first.do("getwindowgeometry", app.window)[2:] == geometry[2:], "another place or size than a cold launch's window")
            check(app.send("window").startswith("visible "), app.send("window"))
            check(app.send("window float on") == "ok" and app.send("window").endswith(" float"), "window float")
            # A real click on a button reaches the app through the window.
            before = app.send("nodes")
            box = re.search(r"\[(\d+),(\d+),(\d+),(\d+)\] clickable text=\"CHECK KEYBOARD\"", before)
            check(box, before)
            left, top, right, bottom = map(int, box.groups())
            scale = int(app.send("window").split()[1].split("x")[0]) / 822  # the phone's own width
            x, y = round((left + right) / 2 * scale), round((top + bottom) / 2 * scale)
            first.do("mousemove", "--window", app.window, x, y, "click", 1)
            for _ in range(100):
                if app.send("nodes") != before:
                    break
                time.sleep(0.05)
            else:
                raise AssertionError(f"a click at {x},{y} changed nothing: {before}")
            app.quit()
            check(not alive(pid), "the instance outlived its launch")
            print(f"ok   warm, first frame after {app.ms} ms: the same window, its commands, a click, and its end", flush=True)

            pid = standby.ready()
            app = Launch(env, second)
            check(app.cold and alive(pid), "a standby of another display took the launch")
            app.quit()
            app = Launch(env, first, "--headless", window=False)
            check(app.cold and alive(pid) and not first.windows(), "a headless launch took a windowed standby")
            app.quit()
            print("ok   another display and a headless launch leave it waiting", flush=True)

            app = Launch(env, first)
            check(not app.cold, app.read())
            app.process.send_signal(signal.SIGKILL)
            for _ in range(100):
                if not alive(pid) and not first.windows():
                    break
                time.sleep(0.05)
            check(not alive(pid) and not first.windows(), "the window outlived its killed launcher")
            print("ok   a killed launcher takes its window along", flush=True)
        finally:
            time.sleep(3.5)  # refills claim their names after at most 3 s
            subprocess.run([ROOT / "apksim", "--stop-standbys"], env=env, stdout=subprocess.DEVNULL, timeout=60)
            for desktop in (first, second):
                desktop.process.terminate()
    print("ART windowed standby checks passed")


if __name__ == "__main__":
    main()
