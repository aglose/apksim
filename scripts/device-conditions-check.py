#!/usr/bin/env python3
"""Checks `battery`, `clock ... frozen` and `debug rtl` on the test app, on both engines: what they answer, that a frozen
clock stays where it is and fires no alarm that is ahead of it, and that the app's bottom bar turns round for right to left, in English too.

    scripts/device-conditions-check.py [LAUNCHER APP.apk]     exits 1 if any check fails"""
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
launcher, apk = sys.argv[1:3] if len(sys.argv) > 2 else (
    str(ROOT / "apksim"), str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
NOON = "2024-05-01T12:00:00Z"
failed = 0


def check(what, got, want):
    global failed
    ok = re.fullmatch(want, got, re.S) is not None
    failed += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f": {got!r}, not {want!r}"))


def run(engine, out):
    log = out / f"{engine}.log"
    with log.open("w") as f:
        app = subprocess.Popen([launcher, "--no-defaults", "--engine", engine, "--headless", "--clock", NOON + ",frozen", "--control", "auto", apk],
                               stdout=f, stderr=subprocess.STDOUT)
    port = None

    def ask(command):
        done = subprocess.run([sys.executable, str(Path(__file__).with_name("ctl.py")), "@" + port[1], command], capture_output=True, text=True)
        return (done.stdout or done.stderr).strip()

    def home():
        """The middle of the bottom bar's Home, across."""
        for _ in range(50):
            found = re.search(r'text="Home"[^\n]*?\[(\d+),\d+[,\]\[]+(\d+),', ask("nodes"))
            if found:
                return (int(found[1]) + int(found[2])) // 2
            time.sleep(0.2)
        return -1

    try:
        end = time.time() + 120
        while time.time() < end and app.poll() is None and "first-frame" not in log.read_text(errors="replace"):
            time.sleep(0.2)
        port = re.search(r"control\D+(?:127\.0\.0\.1:)?(\d{4,5})\b", log.read_text(errors="replace"))
        if not port:
            check(engine + " starts", log.read_text(errors="replace")[-1500:], "a control port")
            return
        say = lambda what: f"{engine}: {what}"
        check(say("the clock of --clock"), ask("clock"), re.escape(NOON) + ".*")
        time.sleep(0.2)
        check(say("and it stays"), ask("clock"), re.escape(NOON) + ".*")
        ask("clock 1714600000000 frozen")
        check(say("clock epoch-ms frozen"), ask("clock"), r"2024-05-01T21:46:40Z.*")
        ask("open apksim://alarms")  # one a second ahead on each clock, one each ten minutes, two whose time has passed
        ask("settle 5000")
        time.sleep(1.5)
        fired = lambda: re.search(r"elapsed: .*?order:[ 0-9]*", ask("nodes") + "order:")[0].strip()
        check(say("a frozen clock reaches no alarm ahead"), fired(), "elapsed: 1 soon: 0 repeat: 1 epoch: 1 cancelled: 0 order:")
        ask("clock 2024-05-01T22:01:40Z frozen")
        ask("settle 5000")
        check(say("and the next one the two that passed"), fired(), r"elapsed: 1 soon: 1 repeat: [12] epoch: [12] cancelled: 0 order: 10")
        ask("back")
        ask("clock 2024-05-02T00:00:00Z")
        time.sleep(0.2)
        check(say("clock runs again"), ask("clock"), r"2024-05-02T00:00:0\d\.\d+Z.*")
        check(say("clock with a wrong word"), ask("clock 2024-05-02T00:00:00Z later"), r"error: usage: clock.*")
        check(say("battery"), ask("battery 42 usb"), r"battery: 42%, usb, saver off")
        check(say("battery saver on a charger"), ask("battery saver on"), r"error: battery saver does not go on.*")
        check(say("battery saver"), ask("battery unplugged saver on"), r"battery: 42%, unplugged, saver on")
        check(say("a charger ends it"), ask("battery ac"), r"battery: 42%, ac, saver off")
        check(say("battery alone"), ask("battery"), r"battery: 42%, ac, saver off")
        ask("home")
        check(say("battery behind the home screen"), ask("battery 43"), r"battery: 43%, ac, saver off")
        check(say("debug rtl there"), ask("debug rtl off"), r"ok.*|unchanged")
        ask("resume")
        left = home()
        check(say("debug rtl on"), ask("debug rtl on"), r"ok.*")
        ask("settle 5000")
        check(say("config"), ask("config"), r".*ldrtl.*")
        right = home()
        check(say("the bottom bar turned round"), f"{0 < left < right}", "True")
        ask("debug rtl off")
        ask("settle 5000")
        check(say("and back"), str(home()), str(left))
    finally:
        if port:
            ask("quit")
        try:
            app.wait(20)
        except subprocess.TimeoutExpired:
            app.kill()


with tempfile.TemporaryDirectory() as tmp:
    for engine in ("apksim", "art"):
        run(engine, Path(tmp))
sys.exit(1 if failed else 0)
