#!/usr/bin/env python3
"""A timed swipe flings as a device's `input swipe` does, and a press held in place does not scroll (issue 346).

Usage: swipe-check.py PORT
Drives a running instance of the test app (phone device, Home tab: a list of evenly spaced "Item N" rows, whose spacing it reads off the list) over its
--control port. A 500 px swipe over 300 ms, and one with no duration (300 ms by default), must scroll further than the
drag (a fling); over 1000 ms about the drag distance; `drag` (which holds before lifting)
the drag distance and no more; `swipe X Y X Y 1500` must not scroll.
The app is restarted before each swipe and left on a fresh Home tab. Exit 0 when it passes, 1 otherwise.
"""
import re
import socket
import sys
import time


def main():
    port = int(sys.argv[1])

    def ctl(cmd, timeout=30.0):
        with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
            s.sendall((cmd + "\n").encode())
            buf = b""
            while not buf.endswith(b"\n"):
                chunk = s.recv(65536)
                if not chunk:
                    raise RuntimeError(f"connection closed before the reply to {cmd!r}")
                buf += chunk
            return buf.decode(errors="replace").strip()

    grid = []  # where "Item 1" starts and how far apart the rows are, read off the list at its top

    def scrolled():
        rows = re.findall(r'\[\d+,(-?\d+),\d+,\d+\] text="Item (\d+)"', ctl("nodes"))
        if not rows:
            raise RuntimeError("no list item on screen")
        if not grid:
            if len(rows) < 2 or rows[0][1] != "1" or rows[1][1] != "2":
                raise RuntimeError("the list did not start at its top")
            grid.extend((int(rows[0][0]), int(rows[1][0]) - int(rows[0][0])))
        return grid[0] + grid[1] * (int(rows[0][1]) - 1) - int(rows[0][0])

    def swipe(args, ms):
        ctl("restart")
        ctl("settle 10000")
        if scrolled() != 0:
            raise RuntimeError("the list did not start at its top")
        if ctl(args) != "ok":
            raise RuntimeError("swipe was not answered")
        time.sleep(ms / 1000 + 0.3)
        ctl("settle 15000")
        return scrolled()

    drag = 500 - 16  # the drag less the 8 dp touch slop
    failed = []
    for name, args, ms, ok in (
            # The margins, and nothing faster than 300 ms, are from when a long loop turn in a slow image read as a slower
            # swipe, or as a finger that had stopped (no fling: 484 px, #948). Host's Drag.swipe gives each move its time now.
            ("500 px in 300 ms", "swipe 411 1300 411 800 300", 300, lambda d: d > drag + 40),
            ("500 px, no duration", "swipe 411 1300 411 800", 300, lambda d: d > drag + 40),
            ("500 px in 1000 ms", "swipe 411 1300 411 800 1000", 1000, lambda d: drag - 16 <= d < drag + 150),
            ("a 500 px drag in 300 ms", "drag 411 1300 411 800 300", 420, lambda d: drag - 16 <= d <= drag + 16),
            ("a 1500 ms press", "swipe 411 900 411 900 1500", 1500, lambda d: d == 0)):
        d = swipe(args, ms)
        print(f"{name}: scrolled {d} px")
        if not ok(d):
            failed.append(name)
    ctl("restart")
    ctl("settle 10000")
    if failed:
        print("swipe-check: FAILED: " + ", ".join(failed), file=sys.stderr)
        return 1
    print("swipe-check: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
