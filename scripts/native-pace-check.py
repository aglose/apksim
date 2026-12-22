#!/usr/bin/env python3
"""Native code's callbacks on the main thread of a running instance, while its screen animates: the test app's
`apksim://nativepace` (NativePaceActivity, testapks/loader-fixture/loaderfixture.c). Checks that
the callback of a ready descriptor on the main thread's ALooper runs at once, not at the next frame line (a Flutter
engine runs its tasks through a timerfd there, several for a frame). The display must
report 120 Hz, the rate frames are drawn at.

    native-pace-check.py [APP.apk] [--port N]

A test run has no such frame loop. Standard library only."""
import argparse, json, os, re, socket, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ap = argparse.ArgumentParser()
ap.add_argument("apk", nargs="?", default=str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
ap.add_argument("--port", type=int, default=7463)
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


def said(pattern, seconds=40):
    """The match of [pattern] in what the screen says, waited for."""
    deadline = time.monotonic() + seconds
    while True:
        try:
            text = command("nodes")
        except OSError:
            text = ""
        m = re.search(pattern, text)
        if m or time.monotonic() > deadline:
            return m, text
        time.sleep(.2)


def launched(options, look):
    env = {**os.environ, "APKSIM_STANDBY": "0"}
    log = ROOT / "work/native-pace-check.log"
    log.parent.mkdir(exist_ok=True)
    with open(log, "w") as out:
        app = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--control", str(a.port), "--activity", "dev.apksim.composeapp/.NativePaceActivity",
                                *options, a.apk], stdin=subprocess.DEVNULL, stdout=out, stderr=out, env=env)
        try:
            m, text = said(r"checked (.*?)(?:\\n|\n|\")")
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


def at_120(checked, text):
    m = re.search(r"fd callback median (\d+) us, p90 (\d+) us", text)
    check(m and int(m.group(1)) < 1000, f"a ready descriptor's callback runs after {m.group(1) if m else '?'} us (p90 {m.group(2) if m else '?'})")
    check("display 120 Hz" in text, "the display reports 120 Hz")


launched([], at_120)
sys.exit(1 if fails else 0)
