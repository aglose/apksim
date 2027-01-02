#!/usr/bin/env python3
"""Checks `cutout NAME` and `--cutout NAME` on the test app, on both engines: where each cutout Developer options simulate
is on a 411 x 891 dp phone of density 2, what the app's window is told of it, and that it turns with the display.

    scripts/cutout-check.py [LAUNCHER APP.apk]                  exits 1 if any check fails
    scripts/cutout-check.py --docker IMAGE --port PORT APP.apk  the default engine alone, in the Linux image"""
from pathlib import Path
import os
import re
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
image, host_port = (sys.argv[2], sys.argv[4]) if sys.argv[1:2] == ["--docker"] else (None, None)
launcher, apk = ("", os.path.abspath(sys.argv[5])) if image else sys.argv[1:3] if len(sys.argv) > 2 else (
    str(ROOT / "apksim"), str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
failed = 0


def check(what, got, want):
    global failed
    ok = want in got
    failed += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f": {got!r}, without {want!r}"))


def sides(left, top, right, bottom):
    return f"Insets{{left={left}, top={top}, right={right}, bottom={bottom}}}"


def run(engine, out):
    log = out / f"{engine}.log"
    command = [launcher, "--no-defaults", "--engine", engine, "--headless", "--cutout", "hole", "--control", "auto", apk]
    if image:
        command = ["docker", "run", "--rm", "-p", f"127.0.0.1:{host_port}:{host_port}", "-v", f"{apk}:/work/app.apk:ro", image,
                   "--headless", "--cutout", "hole", "--control", host_port, "--control-bind", "0.0.0.0", "app.apk"]
    with log.open("w") as f:
        app = subprocess.Popen(command, stdout=f, stderr=subprocess.STDOUT)
    port = None

    def ask(command):
        # Not through ctl.py, which finds an instance by its process: one in a container has none here.
        with socket.create_connection(("127.0.0.1", int(port[1])), timeout=60) as s:
            s.sendall(command.encode() + b"\n")
            return s.makefile("r", encoding="utf-8").readline().strip()

    def insets():
        ask("settle 5000")
        return ask("insets")

    try:
        end = time.time() + 120
        while time.time() < end and app.poll() is None and "first-frame" not in log.read_text(errors="replace"):
            time.sleep(0.2)
        port = re.fullmatch("(.+)", host_port) if image and "first-frame" in log.read_text(errors="replace") else re.search(r"control\D+(?:127\.0\.0\.1:)?(\d{4,5})\b", log.read_text(errors="replace"))
        if not port:
            check(engine + " starts", log.read_text(errors="replace")[-1500:], "a control port")
            return
        say = lambda what: f"{engine}: {what}"
        check(say("the one of --cutout"), ask("cutout"), "hole [Rect(30, 30 - 98, 97)] safe=Rect(0, 97 - 0, 0)")
        # As SystemUI makes it: 24 dp, or as far down as the cutout.
        check(say("its status bar"), insets(), "DecorView Insets{left=0, top=97,")
        check(say("tall"), ask("cutout tall"), "tall [Rect(315, 0 - 507, 96)] safe=Rect(0, 96 - 0, 0)")
        check(say("the app's window has it"), insets(), "cutout=[315,0][507,96] safe=" + sides(0, 96, 0, 0))
        ask("rotate right")
        check(say("turned: the window"), insets(), "cutout=[0,315][96,507] safe=" + sides(96, 0, 0, 0))
        check(say("turned: cutout"), ask("cutout"), "tall [Rect(0, 315 - 96, 507)] safe=Rect(96, 0 - 0, 0)")
        check(say("turned: the status bar"), ask("insets"), "DecorView Insets{left=0, top=48,")
        ask("rotate left")
        check(say("double"), ask("cutout double"), "double [Rect(267, 0 - 555, 64), Rect(267, 1718 - 555, 1782)] safe=Rect(0, 64 - 0, 64)")
        check(say("double: the status bar"), insets(), "DecorView Insets{left=0, top=64,")
        check(say("double: the window"), ask("insets"), "cutout=[267,0][555,64][267,1718][555,1782] safe=" + sides(0, 64, 0, 64))
        check(say("corner"), ask("cutout corner"), "corner [Rect(726, 0 - 822, 96)] safe=Rect(0, 96 - 0, 0)")
        check(say("waterfall"), ask("cutout waterfall"), "waterfall [] safe=Rect(40, 0 - 40, 0)")
        check(say("waterfall: the window"), insets(), "safe=" + sides(40, 0, 40, 0))
        ask("rotate right")
        check(say("waterfall, turned: the status bar starts below the curve"), insets(), "DecorView Insets{left=0, top=88,")
        ask("rotate left")
        check(say("another name"), ask("cutout round"), "usage: cutout [none|hole|tall|double|corner|waterfall]")
        check(say("none"), ask("cutout none"), "none")
        plain = insets()
        check(say("the plain display"), plain, "DecorView Insets{left=0, top=48,")
        check(say("without one"), str("cutout=" in plain), "False")
    finally:
        if port:
            ask("quit")
        try:
            app.wait(20)
        except subprocess.TimeoutExpired:
            app.kill()


with tempfile.TemporaryDirectory() as tmp:
    for engine in ("apksim",) if image else ("apksim", "art"):
        run(engine, Path(tmp))
sys.exit(1 if failed else 0)
