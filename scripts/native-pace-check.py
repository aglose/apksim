#!/usr/bin/env python3
"""Native code's callbacks on the main thread of a running instance, while its screen animates: the test app's
`apksim://nativepace` (NativePaceActivity, testapks/loader-fixture/loaderfixture.c). Checks that

- the callback of a ready descriptor on the main thread's ALooper runs at once, not at the next frame line (a Flutter
  engine runs its tasks through a timerfd there, several for a frame);
- AChoreographer's frame callbacks come one frame apart, soon after their vsync by CLOCK_MONOTONIC;
- so do those of a thread native code made, which no Java call was made on;
- so do those of Java's Choreographer on a HandlerThread;
- the display reports 120 Hz, the rate frames are drawn at, to Java and to AChoreographer's refresh rate callback;
  under --max-fps the callbacks come at the cap and the display still says 120;
- both keep to a viewer's display (`vsync`): 60 a second on a 60 Hz one, and still 120 on a 240 Hz one;
- the screen can be left before its checks have begun;
- frames that throw lose no AChoreographer callback when the app runs on after a crash (-Dapksim.crashes=log);
- a view's touches are unbuffered only if it asked, not because another's earlier gesture did.

    native-pace-check.py [APP.apk] [--port N] [--case NAME]...

The cases are left-early, 120, cap-60, viewer-60, viewer-240, crash and touch; crash, touch and left-early time nothing,
so they run on a busy Mac too. choreographer-check.sh has the vsyncs of more displays, on a simulated clock. A test
run has no such frame loop: NativeLoaderTest checks the functions there. Standard library only."""
import argparse, json, os, re, socket, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ap = argparse.ArgumentParser()
ap.add_argument("apk", nargs="?", default=str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
ap.add_argument("--port", type=int, default=7463)
ap.add_argument("--case", action="append", choices=["left-early", "120", "cap-60", "viewer-60", "viewer-240", "crash", "touch"])
a = ap.parse_args()
fails = 0


def check(ok, what):
    global fails
    print(("ok  " if ok else "FAIL"), what, flush=True)
    fails += not ok


def command(line):
    with socket.create_connection(("127.0.0.1", a.port), timeout=60) as conn:
        conn.sendall((line + "\n").encode())
        return conn.makefile().readline().strip()


def said(pattern, seconds=40, viewer=0):
    """The match of [pattern] in what the screen says, waited for; meanwhile with a viewer's display of [viewer] Hz."""
    deadline = time.monotonic() + seconds
    while True:
        try:
            if viewer:
                command(f"vsync {round(1_000_000 / viewer)} 0")
            text = command("nodes")
        except OSError:
            text = ""
        m = re.search(pattern, text)
        if m or time.monotonic() > deadline:
            return m, text
        time.sleep(.2)


CHECKED = r"checked (.*?)(?:\\n|\n|\")"


def launched(case, options, look, viewer=0, activity="NativePaceActivity"):
    if a.case and case not in a.case:
        return
    env = {**os.environ, "APKSIM_STANDBY": "0"}
    log = ROOT / "work/native-pace-check.log"
    log.parent.mkdir(exist_ok=True)
    with open(log, "w") as out:
        app = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--no-network", "--control", str(a.port), "--activity", f"dev.apksim.composeapp/.{activity}",
                                *options, a.apk], stdin=subprocess.DEVNULL, stdout=out, stderr=out, env=env)
        try:
            if look in (left_early, thrown, touched):
                return look(app)
            m, text = said(CHECKED, viewer=viewer)
            if not m:
                return check(False, f"the screen did not finish: {text[:300]} (log: {log})")
            look(m.group(1), text)
        finally:
            try:
                command("quit")
            except OSError:
                pass
            try:
                app.wait(20)
            except subprocess.TimeoutExpired:
                app.kill()


def left_early(app):
    """Leaves the screen with `back` as soon as it is there."""
    deadline = time.monotonic() + 40
    here = ""
    while time.monotonic() < deadline and app.poll() is None and "NativePaceActivity" not in here:
        try:
            here = command("activity")
        except OSError:
            time.sleep(.02)
    try:
        command("back")
        time.sleep(3)
        alive = command("ping")
    except OSError:
        alive = ""
    check("NativePaceActivity" in here and (alive == "pong" or app.poll() == 0), f"left before its checks began: {alive or app.poll()}")


def frames(text, hz):
    period = 1_000_000 // hz  # between two frames; the display's is 8333 us under any cap
    for who in ("choreographer", "native thread"):
        m = re.search(who + r" period (\d+) us, median interval (\d+) us, latest (\d+) us", text)
        told, interval, late = map(int, m.groups()) if m else (0, 0, 0)
        check(m and abs(told - 8333) < 10, f"{who}: AChoreographer says the display's frame is {told} us")
        check(abs(interval - period) <= period // 8, f"{who}: its callbacks come {interval} us apart")
        check(m and late < 50_000, f"{who}: the latest ran {late} us after its vsync")
    m = re.search(r"java thread median interval (\d+) us", text)
    check(m and abs(int(m.group(1)) - period) <= period // 8, f"a Java Choreographer of another thread: its callbacks come {m.group(1) if m else '?'} us apart")
    check("display 120 Hz" in text, "the display reports 120 Hz")


def at_120(checked, text):
    m = re.search(r"fd callback median (\d+) us, p90 (\d+) us", text)
    check(m and int(m.group(1)) < 1000, f"a ready descriptor's callback runs after {m.group(1) if m else '?'} us (p90 {m.group(2) if m else '?'})")
    check(checked == "ok", f"AChoreographer's 20 frames, delay and timeline: {checked}")
    frames(text, 120)


def at_60(checked, text):
    check(checked == "ok", f"with --max-fps 60: {checked}")
    frames(text, 60)


def opened(url):
    """Opens [url] over the first screen, once that is there."""
    said("Stack 1")
    return command(f"open {url}")


def thrown(app):
    opened("apksim://nativepace?crash")
    m, text = said(CHECKED, 20)
    check(m and m.group(1) == "ok", f"20 frames of AChoreographer's while every other Java frame throws: {m.group(1) if m else text[:300]}")


def touched(app):
    opened("apksim://nativepace?touch")
    said("not touched")
    command("swipe 400 300 400 600 300")
    command("settle")
    command("tap 400 1400")
    m, text = said(r"asked before: ([^\"\\\n]*)", 10)
    check(m and m.group(1).strip() == "false", f"unbuffered touches asked for before the lower view's DOWN: {m.group(1) if m else text[:300]}")


launched("left-early", [], left_early)
launched("120", [], at_120)
launched("cap-60", ["--max-fps", "60"], at_60)
launched("viewer-60", [], lambda checked, text: frames(text, 60), viewer=60)
launched("viewer-240", [], lambda checked, text: frames(text, 120), viewer=240)
launched("crash", ["--jvm", "-Dapksim.crashes=log"], thrown, activity="SecondActivity")
launched("touch", [], touched, activity="SecondActivity")
sys.exit(1 if fails else 0)
