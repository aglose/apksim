#!/usr/bin/env python3
"""Queued touch moves and wheel events are merged at dispatch; everything else keeps its order (issue 450).

Usage: input-merge-check.py PORT
Drives a running instance of the test app (phone device) over its --control port. A touch down, 200 touch moves and
a touch up sent as one burst must merge where they queued up (`stats` inputMerged), the moves and the up must arrive
(the Home list moves and the screen settles), and a burst of wheel events must merge too. So must a burst of two fingers'
moves on apksim://touches, named in one line and each in its own, with both fingers where the last of theirs had them and
none moved by a finger that is not down. The app is restarted first and left on a fresh Home tab. Exit 0 when it passes, 1
otherwise.

Where the list ends up is not checked, only that it moved: which moves survive the merge depends on how the burst
arrives, and the fling follows from them. Survivors bunched at the drag's end read as a finger slowing down hard, and
the fling then runs backwards (paced moves at y 700, 620, 600 do it every time). From the top of the list that fling
brought it back to exactly where it started, and the check failed 1 run in ~28 in CI, 2 in 25 on a Mac. So the burst
starts from a scrolled list, where no fling ends on the starting pixel, and the list is also read while it moves.
"""
import re
import socket
import sys
import time


def main():
    port = int(sys.argv[1])

    def burst(cmds, timeout=60.0):
        """Every command in one write, as a backlogged client's; the replies, one per command."""
        with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
            s.sendall(("\n".join(cmds) + "\n").encode())
            buf = b""
            while buf.count(b"\n") < len(cmds):
                chunk = s.recv(65536)
                if not chunk:
                    raise RuntimeError("connection closed before every reply")
                buf += chunk
            return buf.decode(errors="replace").splitlines()

    def ctl(cmd):
        return burst([cmd])[0]

    def merged():
        return int(re.search(r"inputMerged=(\d+)", ctl("stats")).group(1))

    def first_item():
        """(number, -top) of the first list row on screen: grows as the list scrolls, even while that row is still
        partly on screen (the test app's header is taller than a short drag)."""
        m = re.search(r'\[\d+,(-?\d+),\d+,\d+\] text="Item (\d+)"', ctl("nodes"))
        return (int(m.group(2)), -int(m.group(1))) if m else (-1, 0)

    failed = []

    def check(ok, what):
        print(("ok    " if ok else "FAIL  ") + what)
        if not ok:
            failed.append(what)

    ctl("restart")
    ctl("settle 10000")
    # Off the top first, with a drag that does not fling (drag-check.py: the same distance every time).
    ctl("drag 400 1400 400 1000")
    ctl("settle 10000")
    top = first_item()
    before = merged()
    moves = [f"touch move 400 {1400 - 4 * i}" for i in range(1, 201)]
    replies = burst(["touch down 400 1400"] + moves + ["touch up 400 600"])
    check(all(r == "ok" for r in replies), "every touch command answered ok")
    seen = top
    deadline = time.monotonic() + 0.3
    while seen == top and time.monotonic() < deadline:
        read = first_item()
        if read[0] > 0:  # a read that found no row says nothing about the list
            seen = read
    settled = ctl("settle 10000")
    check(settled.startswith("settled"), f"the screen settles after the burst ({settled})")
    n = merged() - before
    check(10 <= n <= 199, f"queued moves merged ({n} of 200)")
    now = first_item()
    check(top[0] > 0 and now[0] > 0 and (seen != top or now != top), "the list moved, so the moves and the up arrived "
          f"(Item {top[0]} at y {-top[1]} -> Item {seen[0]} at y {-seen[1]} -> Item {now[0]} at y {-now[1]})")

    before = merged()
    replies = burst(["wheel 400 900 1"] * 60)
    check(all(r == "ok" for r in replies), "every wheel command answered ok")
    ctl("settle 10000")
    n = merged() - before
    check(n >= 10, f"queued wheel events at one point merged ({n} of 60)")

    ctl("restart apksim://touches")
    ctl("settle 10000")
    with socket.create_connection(("127.0.0.1", port), timeout=10) as log:
        log.sendall(b"logwatch\n")
        heard = b""

        def until(text):
            """What the pad logged, read until TEXT has come; each event with where its fingers were."""
            nonlocal heard
            while text.encode() not in heard:
                chunk = log.recv(65536)
                if not chunk:
                    raise RuntimeError("the log ended")
                heard += chunk
            lines = re.findall(r"\ttouches\t(.*)|touches\t(.*)", heard.decode(errors="replace"))
            return [a or b for a, b in lines]

        before = merged()
        both = [f"touch move id 0 {100 + i} {300 + i} 1 {500 - i} {900 - i}" for i in range(1, 101)]
        each = [line for i in range(1, 101) for line in (f"touch move id 1 {400 - i} {800 - i}", f"touch move id 0 {200 + i} {400 + i}")]
        replies = burst(["touch down 100 300", "touch second-down 500 900 1", *both, *each, "touch second-up 300 500 0",
                         "touch move id 1 310 710", "touch move id 0 1 1", "touch up 310 710 1"])
        check(all(r == "ok" for r in replies), "every command of two fingers answered ok")
        received = until("\tUP 1:310,710")
        n = merged() - before
        # With all of them queued the app gets one before the finger lifts and one after: 299 of 300 merged, and 1 of 2
        # (the lifted finger's, which counts when it waited behind the other's).
        check(100 <= n <= 300, f"two fingers' queued moves merged ({n} of 302)")
        moves = [line for line in received if line.startswith("MOVE") and " 0:" in line]
        check(moves[-1:] == ["MOVE 0:300,500 1:300,700"], f"both fingers reached their last places ({moves[-1:]})")
        check(received[-3:] == ["POINTER_UP 0:300,500 1:300,700", "MOVE 1:310,710", "UP 1:310,710"],
              f"a move of the lifted finger neither comes nor holds up the other's ({received[-3:]})")

    ctl("restart")
    ctl("settle 10000")
    print("input-merge-check: " + ("FAILED: " + "; ".join(failed) if failed else "passed"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
