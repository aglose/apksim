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


def run(engine, out, apk, options, checks):
    log = out / f"{engine}-{Path(apk).stem}.log"
    name = f"apksim-cutout-{os.getpid()}"
    command = [launcher, "--no-defaults", "--engine", engine, "--headless", *options, "--control", "auto", apk]
    if image:
        command = ["docker", "run", "--rm", "--name", name, "-p", f"127.0.0.1:{host_port}:{host_port}", "-v", f"{apk}:/work/app.apk:ro", image,
                   "--headless", *options, "--control", host_port, "--control-bind", "0.0.0.0", "app.apk"]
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
        checks(lambda what: f"{engine}: {what}", ask, insets)
    finally:
        if port:
            try:
                ask("quit")
            except OSError:
                pass  # it hangs, or has ended: what follows ends it
        try:
            app.wait(20)
        except subprocess.TimeoutExpired:
            app.kill()
        if image:  # with the client gone the container would stay, and its port with it
            subprocess.run(["docker", "rm", "-f", name], capture_output=True)


def cutouts(say, ask, insets):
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


def between_the_bars(say, ask, insets):
    """An app for Android 14 or lower: the window keeps its content clear of the bars and the cutout, and a view with
    fitsSystemWindows in it hears of neither, so that it is not padded again."""
    screen = {"tall": "0,96,822,1734", "waterfall": "40,48,782,1734", "double": "0,64,822,1718", "none": "0,48,822,1734"}
    # It handles the turn itself (configChanges), so the same window hears of the cutout at its new side.
    turned = {"tall": ("0,48,1686,774", "96,48,1782,774"), "double": ("64,48,1718,774",) * 2, "waterfall": ("0,88,1782,774",) * 2}
    for name, sides in turned.items():
        ask("cutout " + name)
        for side, bounds in zip(("left", "right"), sides):
            ask("rotate " + side)
            insets()
            check(say(f"{name}, turned {side}: clear of the cutout where it is now"), ask("nodes"), f'[{bounds}] clickable text="inside"')
            ask("rotate portrait")
            insets()
            check(say(f"{name}, and back"), ask("nodes"), f'[{screen[name]}] clickable text="inside"')
    for text in ("inside", "behind navigation", "behind status"):  # a tap asks for the next: one bar translucent, one layout flag
        for name, bounds in screen.items():
            ask("cutout " + name)
            insets()
            check(say(f"{name}, {text}: clear of the bars and the cutout once"), ask("nodes"), f'[{bounds}] clickable text="{text}"')
        ask("tap 411 900")
        insets()
    # A dialog in the middle, 200 pixels tall: only a cutout that reaches it counts.
    for name, bounds in (("tall", "0,791,822,991"), ("double", "0,791,822,991"), ("waterfall", "40,791,782,991"), ("none", "0,791,822,991")):
        ask("cutout " + name)
        insets()
        check(say(f"{name}: a dialog in the middle"), ask("nodes"), f'[{bounds}] text="low"')


with tempfile.TemporaryDirectory() as tmp:
    for engine in ("apksim",) if image else ("apksim", "art"):
        run(engine, Path(tmp), apk, ["--cutout", "hole"], cutouts)
        run(engine, Path(tmp), str(ROOT / "testapks/back-fixture/back-fixture.apk"), ["--activity", ".Padded"], between_the_bars)
sys.exit(1 if failed else 0)
