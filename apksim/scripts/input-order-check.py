#!/usr/bin/env python3
"""Back, keys and text sent before and after an `open` reach the screen they were sent to (issue 1178).

Usage: input-order-check.py PORT [--limits]
Drives a running instance of the test app over its --control port, on one connection as drive.py does (each command
after the last one's answer) and on two:
- text, and Back, answered before an `open` reach the old screen, however many loop turns they take, and what they
  post is done first (Back on the root activity sends the app home, and the `open` brings it back);
- Back in the three-button navigation bar is one of them (drawn for a stream that asks for the bars);
- text and Back sent right after an `open` reach the new screen, not a window with no layout yet;
- other clients are answered while an `open` waits for the input before it, and `restart` answers one that waits;
- behind the home screen nothing is held.
--limits: the longest waits instead (about 30 s): keys for a window that never comes, and an `open` behind input that
takes minutes. The app is restarted first and left on a fresh start screen. Exit 0 when it passes, 1 otherwise.
"""
import re
import socket
import sys
import threading
import time

ROUNDS = 6  # an `open` then lost the input after it in 6 to 10 of 10 rounds


class Client:
    def __init__(self, port):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=30)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.f = self.s.makefile("rw")

    def __call__(self, cmd):
        self.f.write(cmd + "\n")
        self.f.flush()
        return self.f.readline().strip()


def main():
    port = int(sys.argv[1])
    do, other = Client(port), Client(port)
    failed = []

    def check(ok, what):
        print(("ok    " if ok else "FAIL  ") + what, flush=True)
        if not ok:
            failed.append(what)

    def fresh(*cmds):
        do("restart")
        do("settle 10000 200")
        for c in cmds:
            do(c)
        if cmds:
            do("settle 10000 200")

    def stack():
        return re.sub(r"[\w.]*\.(\w+)Activity=", r"\1=", do("stack"))

    def field():
        m = re.search(r'text="([^"]*)"', do("nodes"))
        return m.group(1) if m else ""

    def until(read, want):
        """What `read` answers once it is `want`, or after 5 s."""
        end = time.monotonic() + 5
        while (got := read()) != want and time.monotonic() < end:
            time.sleep(0.05)
        return got

    def rounds(what, want, one):
        got = [one() for _ in range(ROUNDS)]
        bad = [g for g in got if g != want]
        check(not bad, f"{what}: {want!r} in {ROUNDS - len(bad)} of {ROUNDS} rounds" + (f", else {sorted(set(bad))}" if bad else ""))

    def done():
        fresh()
        print("input-order-check: " + ("FAILED: " + "; ".join(failed) if failed else "passed"))
        return 1 if failed else 0

    if "--limits" in sys.argv:
        def timed(cmd):
            t = time.monotonic()
            return do(cmd), time.monotonic() - t

        fresh()
        do("open apksim://edittext?window=never")
        do("type hello")
        said, took = timed("open apksim://timezone")
        check(said.startswith("opening in") and 4 < took < 10, f"keys wait 5 s for a window that never comes, then go ({took:.1f} s)")
        check(until(lambda: "TimeZone=resumed" in stack(), True), "and the open after them starts its screen")
        fresh()
        do("rotary 1 100 1000")
        said, took = timed("open apksim://timezone")
        check(said.startswith("opening in") and 19 < took < 25, f"an open behind 100 s of input runs after 20 s ({took:.1f} s)")
        return done()

    # Input before the `open`. The text takes many loop turns, so an `open` that does not wait always overtakes it and
    # the Back behind it; how the threads are scheduled does not matter.
    def text_then_open():
        fresh("open apksim://edittext")
        do("type hello world")
        do("open apksim://timezone")
        until(stack, "TimeZone=resumed; EditText=stopped; Main=stopped")
        do("back")
        until(stack, "EditText=resumed; Main=stopped")
        return field()

    def back_then_open():
        fresh("open apksim://edittext")
        do("type hello world")
        do("back")
        do("open apksim://timezone")
        return until(stack, "TimeZone=resumed; Main=stopped")

    # Nothing else queued: the `open` is read in the turn that dispatches the Back, which only posts the way home.
    def root_back_then_open():
        fresh()
        do("back")
        do("open apksim://timezone")
        until(stack, "TimeZone=resumed; Main=stopped")
        return "behind the home screen" if "in background" in do("settle 5000 200") else stack()

    def button_back_then_open():
        fresh("open apksim://edittext")
        do(f"tap {width * 0.3:.0f} {height - 48}")
        do("open apksim://timezone")
        do("settle 5000 200")
        return until(stack, "TimeZone=resumed; Main=stopped")

    # Input after the `open`, before the new screen's window has its first layout.
    def open_then_text():
        fresh()
        do("open apksim://edittext")
        do("type hello world")
        return until(field, "hello world")

    def open_then_back():
        fresh()
        do("open apksim://timezone")
        do("back")
        do("settle 5000 200")
        return until(stack, "Main=resumed")

    rounds("text, then open", "hello world", text_then_open)
    rounds("text and back, then open", "TimeZone=resumed; Main=stopped", back_then_open)
    rounds("back on the root activity, then open", "TimeZone=resumed; Main=stopped", root_back_then_open)
    nav = re.search(r"nav (\w+)", do("bars")).group(1)
    width, height = map(int, re.search(r"(\d+)x(\d+) px", do("size")).groups())
    do("bars nav buttons")
    with socket.create_connection(("127.0.0.1", port)) as stream:
        stream.sendall(b"stream 50 bars\n")
        threading.Thread(target=lambda: [None for _ in iter(lambda: stream.recv(1 << 16), b"")], daemon=True).start()
        rounds("Back in the navigation bar, then open", "TimeZone=resumed; Main=stopped", button_back_then_open)
        stream.shutdown(socket.SHUT_RDWR)
    do("bars nav " + nav)
    rounds("open, then text", "hello world", open_then_text)
    rounds("open, then back", "Main=resumed", open_then_back)

    def waiting(cmd):
        """Sends `cmd` on the other connection; its answer and how long that took, once the thread is joined."""
        out = []

        def run():
            t = time.monotonic()
            out.extend([other(cmd), time.monotonic() - t])

        thread = threading.Thread(target=run, daemon=True)
        thread.start()
        time.sleep(0.1)
        return thread, out

    # Reads are answered while the `open` waits for about a second of text.
    fresh("open apksim://edittext")
    do("type " + "x" * 150)
    thread, opened = waiting("open apksim://timezone")
    seen, reads = set(), []
    while thread.is_alive():
        t = time.monotonic()
        seen.add(stack())
        do("nodes")
        reads.append(time.monotonic() - t)
        time.sleep(0.02)
    thread.join()
    check("EditText=resumed; Main=stopped" in seen and len(reads) > 3 and opened[0].startswith("opening in"),
          f"{len(reads)} reads answered while an open waited {opened[1]:.1f} s for text, the slowest in {max(reads or [0]) * 1000:.0f} ms")
    until(stack, "TimeZone=resumed; EditText=stopped; Main=stopped")
    do("back")
    until(stack, "EditText=resumed; Main=stopped")
    check(field() == "x" * 150, f"all of that text went to the screen it was typed on ({len(field())} characters)")

    # `restart` drops the input queued, and an `open` behind it: that client is told, not left waiting.
    fresh()
    do("rotary 1 100 1000")
    thread, opened = waiting("open apksim://timezone")
    do("restart")
    thread.join(5)
    check(not thread.is_alive() and opened[0].startswith("error: "), f"a restart answers an open that waits: {opened or 'no answer'}")
    check(until(stack, "Main=resumed") == "Main=resumed", "and that open does nothing")

    # Behind the home screen no window takes keys, for as long as it lasts: they are dropped at once, as before.
    fresh()
    do("home")
    do("back")
    do("type hello")
    said = do("settle 4000 100")
    check(said.startswith("settled"), f"input sent behind the home screen is not held: {said}")
    do("open apksim://timezone")
    check(until(stack, "TimeZone=resumed; Main=stopped") == "TimeZone=resumed; Main=stopped", "an open brings the app back")

    return done()


if __name__ == "__main__":
    sys.exit(main())
