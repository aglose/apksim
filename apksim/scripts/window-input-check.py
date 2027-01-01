#!/usr/bin/env python3
"""Mouse input in the Mac window does not fall behind the pointer (a mouse can report faster than events go out).

Usage: window-input-check.py [APK] (the test app by default; Mac only, opens a window in the background)
Launches the test app with window-input-check.m in its JVM, which sends the window 500 mouse events a second. A drag's
content must stop when the mouse does, with the button still down; so must a scroll by wheel, but for Compose's own
animation of it; a two-finger drag's moves must merge, and keep their times when the app stalls; and a flick must fling
the list on, also when the app stalls while the finger lifts and the whole flick is merged into one event (its moves are
that event's history, or it reads as a finger that stopped).
Then what a recording of the window's input holds: a click on the software keyboard is no touch and leaves the times of
later ones alone, two taps in a stall keep their distance, a gesture that a checkpoint was taken for starts with its DOWN,
and a replay flings as far as the finger did. Exit 0 when it passes.
"""
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEST_APK = ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
HZ = 500
# What the content may still take after the last event: a frame or two, and the read itself. The backlog took 1 to 2 s.
CAUGHT_UP_S = 0.15
# Compose animates a wheel's scroll: at 60 events a second, with no backlog, it went on for 0.5 s after the last.
WHEEL_CAUGHT_UP_S = 0.8


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def main():
    if sys.platform != "darwin":
        print("SKIP: the window is the Mac's")
        return 0
    apk = sys.argv[1] if len(sys.argv) > 1 else str(TEST_APK)
    jdk = (ROOT / "work/jdk.path").read_text().strip()
    jdk = Path(jdk) if jdk.startswith("/") else ROOT / jdk
    control, mouse = free_port(), free_port()
    failed = []

    def check(ok, what):
        print(("ok    " if ok else "FAIL  ") + what, flush=True)
        if not ok:
            failed.append(what)

    def ctl(cmd, port=control):
        with socket.create_connection(("127.0.0.1", port), timeout=30) as s:
            s.sendall((cmd + "\n").encode())
            return s.makefile().readline().strip()

    def merged():
        return int(re.search(r"inputMerged=(\d+)", ctl("stats")).group(1))

    def offset(port=control):
        """How far the Home list is scrolled, in pixels: from any row on screen, as all rows are equally high."""
        rows = {int(n): int(y) for y, n in re.findall(r'\[\d+,(-?\d+),\d+,\d+\] text="Item (\d+)"', ctl("nodes", port))}
        whole = sorted(rows)[1:-1]  # the first and last can be cut off by the list's edges
        if len(whole) < 2:
            raise RuntimeError(f"no list on screen: {rows}")
        pitch = (rows[whole[-1]] - rows[whole[0]]) / (whole[-1] - whole[0])
        return round(whole[0] * pitch - rows[whole[0]])

    def gesture(line):
        """Yields once the last move was sent, and again once the button is up."""
        with socket.create_connection(("127.0.0.1", mouse), timeout=30) as s:
            s.sendall(line.encode())
            yield from s.makefile()

    def keeps_up(name, line, within):
        before, count = offset(), merged()
        events = gesture(line)
        next(events)
        time.sleep(within)
        stopped = offset()
        next(events)
        ctl("settle 10000")
        after, n = offset(), merged() - count
        check(abs(stopped - before) > 100, f"{name} scrolls the list ({stopped - before} px)")
        check(abs(after - stopped) <= 4, f"{name}: the list stops with the mouse (moved {after - stopped} px later)")
        check(n > 0, f"{name}: queued events merged ({n})")
        return after - before

    def stalled():
        """Keeps the app's thread busy for a few hundred ms from 30 ms on: each takes a frame's picture on it."""
        for i in range(8):
            threading.Timer(0.03, ctl, [f"shot {tmp}/{i}.png"]).start()

    def flick(name, dragged, stall):
        """A flick over `dragged` pixels goes on after the finger; stall: while the app's thread is busy as it lifts."""
        before = offset()
        events = gesture(f"drag 200 600 400 {HZ} 120 0 400")
        if stall:
            stalled()
        for _ in events:
            pass
        ctl("settle 10000")
        went = offset() - before
        check(went > 1.3 * dragged, f"{name} flings the list on ({went} px, the finger's part is {dragged})")
        return went

    def saved(seconds=60):
        """The recording so far, and its touches."""
        bundle = Path(tmp) / f"{time.monotonic_ns()}.apkrec"
        ctl(f"rec save {seconds} {bundle}")
        deadline = time.monotonic() + 20
        while not zipfile.is_zipfile(bundle) and time.monotonic() < deadline:
            time.sleep(0.1)
        with zipfile.ZipFile(bundle) as z:
            cp = json.loads(z.read("manifest.json"))["checkpoint"]
            events = [json.loads(line) for line in z.read("input.jsonl").decode().splitlines()]
        touches = [dict(e, at=e.get("at", e["t"])) for e in events if re.fullmatch("(touch2-)?(down|move|up)", e.get("ev", ""))]
        return bundle, cp, touches

    def replayed(bundle, touches, went):
        port = free_port()
        app = subprocess.Popen([ROOT / "apksim", "replay", "--headless", "--control", str(port), "--compare", "none",
                                "--out", f"{tmp}/replay", bundle], env=dict(os.environ, APKSIM_STANDBY="0"),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        try:
            deadline, line = time.monotonic() + 40, ""
            while not re.search(r"\d+/\d+ events", line) or "matched" not in line and "done" not in line:
                if time.monotonic() > deadline:
                    break
                time.sleep(0.3)
                try:
                    line = ctl("replay", port)
                except OSError:
                    pass
            ctl("settle 10000", port)
            there, here = offset(port), offset()
            check(f"{len(touches)}/{len(touches)} events" in line, f"a replay sends all {len(touches)} touches ({line[:60]})")
            check(abs(there - here) < 0.1 * went, f"a replay of the flick ends where it did ({there - here} px off, of {went})")
        finally:
            try:
                ctl("quit", port)
                app.wait(20)
            except (OSError, subprocess.TimeoutExpired):
                app.kill()

    with tempfile.TemporaryDirectory() as tmp:
        agent = Path(tmp) / "window-input-check.dylib"
        subprocess.run(["xcrun", "clang", "-O2", "-fobjc-arc", "-Wall", "-Werror", "-dynamiclib", "-framework", "Cocoa",
                        f"-I{jdk}/include", f"-I{jdk}/include/darwin", ROOT / "scripts/window-input-check.m",
                        "-o", agent], check=True)
        env = dict(os.environ, APKSIM_STANDBY="0", JAVA_TOOL_OPTIONS=f"-agentpath:{agent}={mouse}")
        with open(Path(tmp) / "log", "w+") as log:
            app = subprocess.Popen([ROOT / "apksim", "--window", "background", "--soft-keyboard", "--rec", "input",
                                    "--control", str(control), apk], env=env, stdout=log, stderr=log, stdin=subprocess.DEVNULL)
            try:
                deadline = time.monotonic() + 60
                while True:
                    try:
                        ctl("settle 10000")
                        break
                    except OSError:
                        if app.poll() is not None or time.monotonic() > deadline:
                            log.seek(0)
                            print(log.read()[-3000:])
                            raise SystemExit("window-input-check: the test app did not start")
                        time.sleep(0.3)
                # First of all, as nothing in the window was pressed yet: a click on a key of the software keyboard.
                field = re.search(r"\[(\d+),(\d+),(\d+),(\d+)\] (?:text=\"[^\"]*\" )?field", ctl("nodes"))
                x1, y1, x2, y2 = map(int, field.groups())
                ctl(f"tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
                ctl("settle 10000")
                ctl("window click 205 800")
                time.sleep(0.3)
                ctl("window click 205 90")
                time.sleep(0.3)
                _, cp, touches = saved()
                touches = touches[2:]  # without the tap on the field
                check([t["ev"] for t in touches] == ["down", "up"], f"a click on a key is no touch ({[t['ev'] for t in touches]})")
                off = touches[-1]["at"] - cp["uptime"]
                check(0 <= off < 60000, f"nor does it change the time of the next touch ({off} ms after the app's start)")
                for away in ("home", "lock"):  # the keyboard is not over these: a click where it was brings the app back
                    ctl(away)
                    time.sleep(0.3)
                    ctl("window click 205 800")
                    time.sleep(0.5)
                    check("hidden=none" in ctl("sysbars"), f"a click where the keyboard was brings the app back from {away}")
                ctl("resume")
                ctl("back")
                ctl("settle 10000")

                ctl("drag 400 1400 400 600")  # off the top, past the header
                ctl("settle 10000")

                per_300 = keeps_up("a drag", f"drag 200 650 350 {HZ} 700 2500 350", CAUGHT_UP_S)
                keeps_up("the wheel", f"wheel 200 500 -700 {HZ} 700 2500 0", WHEEL_CAUGHT_UP_S)

                count = merged()
                for _ in gesture(f"pinch 120 300 200 {HZ} 400 0 200"):
                    pass
                ctl("settle 10000")
                check(merged() > count, f"a two-finger drag: queued moves merged ({merged() - count})")

                dragged = round(per_300 / 300 * 200)
                flick("a flick", dragged, stall=False)
                for i in range(3):
                    ctl("drag 400 700 400 1500")
                    ctl("settle 10000")
                    flick("a flick while the app stalls", dragged, stall=True)

                # Compose does not fling on two fingers, stall or not: what the app was sent is in the recording.
                stalled()
                for _ in gesture(f"pan 200 600 400 {HZ} 120 0 400"):
                    pass
                ctl("settle 10000")
                touches = saved()[2]
                pan = touches[max(i for i, t in enumerate(touches) if t["ev"] == "touch2-down"):]
                times = [at for t in pan for at in [h[0] for h in t.get("history", [])] + [t["at"]]]
                gap = max(b - a for a, b in zip(times, times[1:]))
                check(times == sorted(times) and gap < 40 and 100 <= times[-1] - times[0] <= 160,
                      f"a two-finger flick while the app stalls keeps its times ({times[-1] - times[0]} ms in {len(pan)} events, "
                      f"{len(times)} samples at most {gap} ms apart)")

                ctl("drag 400 700 400 1500")
                ctl("settle 10000")
                stalled()
                time.sleep(0.05)
                for _ in range(2):  # 40 ms down each, 100 ms apart: on the header's text, which takes no click
                    for _ in gesture("drag 200 90 90 100 40 0 90"):
                        pass
                    time.sleep(0.1)
                ctl("settle 10000")
                down = [t["at"] for t in saved()[2] if t["ev"] == "down"][-2:]
                up = [t["at"] for t in saved()[2] if t["ev"] == "up"][-2]
                check(90 <= down[1] - up <= 300, f"two taps in a stall keep their distance ({down[1] - up} ms)")

                ctl("rec checkpoint")  # with no input after it none is taken when the next is due, only before the DOWN
                ctl("rec checkpoint every 5")
                time.sleep(5.5)
                went = flick("a flick after a checkpoint", dragged, stall=False)
                bundle, cp, touches = saved(1)
                check(cp["why"] == "before input" and touches[0]["ev"] == "down" and touches[0]["t"] >= cp["uptime"],
                      f"the checkpoint before it has its DOWN ({cp['why']}, {touches[0]['ev']} {touches[0]['t'] - cp['uptime']} ms on)")
                took = touches[-1]["at"] - touches[0]["at"]
                check(100 <= took <= 160, f"the recording has the time it took ({took} ms, in {len(touches)} events)")
                replayed(bundle, touches, went)
            finally:
                try:
                    ctl("quit")
                    app.wait(20)
                except (OSError, subprocess.TimeoutExpired):
                    app.kill()
    print("window-input-check: " + ("FAILED: " + "; ".join(failed) if failed else "passed"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
