#!/usr/bin/env python3
"""Show taps (TapSpots: `debug taps`, Debug > Show Taps) against the test app's apksim://taps.

Usage: show-taps-check.py APK [--window] [--apksim COMMAND]

Headless, always:
- a fresh launch has the option off and show_touches unset, as a device that never used it;
- `debug taps on|off|toggle` answer, write the setting and the app reads it (1, 0) without being restarted;
- taps and a long press reach the app with the option on as with it off;
- a wrong argument is a usage line, answered as a failure (`checked`), and changes nothing;
- `--setting system:show_touches=1` turns it on at launch, and the next launch of the same slot starts off again:
  the setting is LIVE (DeviceSettings), never kept in a data slot.
--window, on a Mac: a window in the background. With a finger held on the blank part of the screen, `wshot` shows a spot
there with the option on and nothing with it off, `shot` never has it, and the spot is gone after the release.
A second finger gets its own spot that follows it, the gesture's end takes both away, the first finger lifting alone takes
only its own, and a one-finger tap after that shows no spot where the second finger was. A finger that lifts while the app is in the background takes its spot
away, however it lifts, and a move of a second finger that is not down draws none.
--apksim COMMAND: how to start apksim (default ./apksim of this checkout); CI runs the headless part inside the Linux
image with it (ci-smoke.sh's `device` part).

Uses its own data slots (--data-slots showtaps) and ports. Exit 0 when everything passes, 1 otherwise.
"""
import os
import re
import shlex
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
failures = []
apksim = [os.path.join(ROOT, "apksim")]


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Instance:
    """One launch of the APK with a --control port; `say` sends a command and returns its one-line reply."""

    def __init__(self, apk, out, *options):
        self.port = free_port()
        self.log_path = os.path.join(out, f"run-{self.port}.log")
        self.log = open(self.log_path, "w")
        cmd = [*apksim, "--control", str(self.port), "--data-slots", "showtaps", *options, apk]
        self.proc = subprocess.Popen(cmd, stdout=self.log, stderr=subprocess.STDOUT, cwd=ROOT)
        deadline = time.time() + 90
        while time.time() < deadline:
            if "first-frame" in open(self.log_path, errors="replace").read():
                break
            if self.proc.poll() is not None:
                raise RuntimeError(f"apksim exited with {self.proc.returncode}, see {self.log_path}")
            time.sleep(0.25)
        else:
            raise RuntimeError(f"no first frame within 90 s, see {self.log_path}")
        self.sock = socket.create_connection(("127.0.0.1", self.port), timeout=10)
        self.file = self.sock.makefile("rw")

    def say(self, command, timeout=20):
        self.sock.settimeout(timeout)
        self.file.write(command + "\n")
        self.file.flush()
        line = self.file.readline()
        if not line:
            raise RuntimeError(f"connection closed before the reply to {command!r}")
        return line.rstrip("\n")

    def text(self, prefix):
        """The first node text that starts with prefix, or None."""
        for m in re.finditer(r'text="((?:[^"\\]|\\.)*)"', self.say("nodes")):
            if m.group(1).startswith(prefix):
                return m.group(1)
        return None

    def centre(self, label):
        m = re.search(r'\[(\d+),(\d+),(\d+),(\d+)\][^\[;]*? text="' + re.escape(label) + '"', self.say("nodes"))
        if not m:
            raise RuntimeError(f"no node {label!r}")
        l, t, r, b = map(int, m.groups())
        return (l + r) // 2, (t + b) // 2

    def wait_text(self, prefix, want, seconds=3.0):
        deadline = time.time() + seconds
        got = self.text(prefix)
        while got != want and time.time() < deadline:
            time.sleep(0.1)
            got = self.text(prefix)
        return got

    def quit(self):
        try:
            self.say("quit", timeout=10)
        except Exception:
            pass
        try:
            self.proc.wait(timeout=20)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
        self.log.close()


def open_taps(inst):
    inst.say("open apksim://taps")
    inst.wait_text("Taps:", "Taps: 0, long presses: 0", seconds=5)
    inst.say("settle 3000 300")


def read(path):
    with open(path, "rb") as f:
        return f.read()


def ppm(path):
    """(width, height, rgb bytes) of a binary PPM (P6)."""
    data = read(path)
    fields, i = [], 0
    while len(fields) < 4:
        while data[i:i + 1].isspace():
            i += 1
        if data[i:i + 1] == b"#":
            i = data.index(b"\n", i)
            continue
        j = i
        while not data[j:j + 1].isspace():
            j += 1
        fields.append(data[i:j])
        i = j
    if fields[0] != b"P6":
        raise RuntimeError(f"{path}: not a binary PPM")
    w, h = int(fields[1]), int(fields[2])
    return w, h, data[i + 1:i + 1 + w * h * 3]


def differing(a, b, top, bottom):
    """Pixels that differ between two same-sized PPMs in the rows from top to bottom (fractions of the height)."""
    wa, ha, pa = a
    wb, hb, pb = b
    if (wa, ha) != (wb, hb):
        return -1
    n = 0
    for y in range(int(ha * top), int(ha * bottom)):
        row = y * wa * 3
        for x in range(wa):
            k = row + x * 3
            if abs(pa[k] - pb[k]) + abs(pa[k + 1] - pb[k + 1]) + abs(pa[k + 2] - pb[k + 2]) > 24:
                n += 1
    return n


def headless(apk, out):
    inst = Instance(apk, out, "--headless", "--fresh")
    try:
        open_taps(inst)
        check(inst.say("debug taps") == "show taps off", "a fresh launch starts with show taps off")
        check(inst.text("show_touches:") == "show_touches: unset", "show_touches has no value until something writes it")
        check(inst.say("checked debug taps sometimes").startswith("failed usage: debug taps"),
              "a wrong argument gets the usage line, as a failure")
        check(inst.say("debug taps") == "show taps off", "and leaves the option as it was")

        inst.say("tap-text Tap me")
        check(inst.wait_text("Taps:", "Taps: 1, long presses: 0") == "Taps: 1, long presses: 0", "a tap reaches the app with it off")

        check(inst.say("debug taps on") == "show taps on", "`debug taps on` turns it on")
        check(inst.wait_text("show_touches:", "show_touches: 1") == "show_touches: 1", "the app reads show_touches 1 at once")

        inst.say("tap-text Tap me")
        check(inst.wait_text("Taps:", "Taps: 2, long presses: 0") == "Taps: 2, long presses: 0", "a tap reaches the app with it on")
        x, y = inst.centre("Long press me")
        inst.say(f"touch down {x} {y}")
        time.sleep(1.0)
        inst.say(f"touch up {x} {y}")
        check(inst.wait_text("Taps:", "Taps: 2, long presses: 1") == "Taps: 2, long presses: 1", "a long press reaches the app with it on")

        check(inst.say("debug taps toggle") == "show taps off", "`debug taps toggle` turns it off")
        check(inst.wait_text("show_touches:", "show_touches: 0") == "show_touches: 0", "the app reads show_touches 0")
        check(inst.say("debug taps toggle") == "show taps on", "and on again")
    finally:
        inst.quit()

    # The setting is the switch, whoever writes it: here --setting, at launch. It is not kept for the next launch.
    inst = Instance(apk, out, "--headless", "--setting", "system:show_touches=1")
    try:
        open_taps(inst)
        check(inst.text("show_touches:") == "show_touches: 1", "--setting system:show_touches=1 reaches the app")
        deadline = time.time() + 3
        state = inst.say("debug taps")
        while state != "show taps on" and time.time() < deadline:
            time.sleep(0.2)
            state = inst.say("debug taps")
        check(state == "show taps on", "and turns show taps on")
    finally:
        inst.quit()
    inst = Instance(apk, out, "--headless")
    try:
        open_taps(inst)
        check(inst.say("debug taps") == "show taps off", "the next launch of the slot starts with it off")
        check(inst.text("show_touches:") == "show_touches: unset", "with show_touches unset again: no slot keeps it")
    finally:
        inst.quit()


def window(apk, out):
    inst = Instance(apk, out, "--window", "background", "--fresh")
    try:
        open_taps(inst)
        # A new window grows to its size, pausing on the way: compare captures only once one is as wide as the content
        # `window` reports (its points, times the display's 1 or 2 pixels each) and stays so for 1.5 s.
        probe = os.path.join(out, "probe.ppm")
        wide = same = 0
        for _ in range(80):
            m = re.search(r"content (\d+)x\d+ pt", inst.say("window"))
            points = int(m.group(1)) if m else 0
            inst.say(f"wshot {probe}")
            was, wide = wide, ppm(probe)[0]
            same = same + 1 if wide == was and min(abs(wide - points), abs(wide - 2 * points)) <= 2 else 0
            if same == 6:
                break
            time.sleep(0.25)
        check(same == 6, f"the window reaches its size ({wide} px wide, for {points} points)")
        time.sleep(0.5)
        def capture(path):
            """A `wshot`, taken again while the system shows the window at another size (Mission Control, say)."""
            for _ in range(20):
                inst.say(f"wshot {path}")
                if ppm(path)[0] == wide:
                    break
                time.sleep(0.25)

        x, y = 411, 260  # the blank top of the screen: nothing there reacts to a touch

        def held(name):
            inst.say(f"touch down {x} {y}")
            time.sleep(0.4)
            w = os.path.join(out, name + ".ppm")
            s = os.path.join(out, name + ".png")
            capture(w)
            inst.say(f"shot {s}")
            inst.say(f"touch up {x} {y}")
            time.sleep(0.6)  # the spot fades in 0.15 s
            return ppm(w), read(s)

        inst.say("debug taps off")
        off_window, _ = held("held-off")
        inst.say("debug taps on")
        on_window, on_shot = held("held-on")
        after = os.path.join(out, "after.ppm")
        after_shot = os.path.join(out, "after.png")
        capture(after)
        inst.say(f"shot {after_shot}")
        after_window = ppm(after)
        spot = differing(off_window, on_window, 0.08, 0.30)
        check(spot > 50, f"a held finger shows a spot in the window with it on ({spot} pixels differ near it)")
        left = differing(off_window, after_window, 0.08, 0.30)
        check(left == 0, f"the spot is gone after the release ({left} pixels differ)")
        # Nothing on the blank top reacts to a touch, so the app's pixels are the same held and released: a spot in
        # `shot` would show as a difference. (With it off they differ anyway: the app shows the setting's value.)
        check(on_shot[:8] == b"\x89PNG\r\n\x1a\n" and on_shot == read(after_shot),
              "`shot` keeps the spot out: the same image with the finger held as after the release")

        # Two fingers, and a release of the first with the second still down: the gesture's end lifts both.
        x2, y2 = 200, 420
        inst.say(f"touch down {x} {y}")
        inst.say(f"touch second-down {x2} {y2}")
        time.sleep(0.4)
        two = os.path.join(out, "two.ppm")
        capture(two)
        inst.say(f"touch up {x} {y}")
        time.sleep(0.6)
        gone = os.path.join(out, "two-after.ppm")
        capture(gone)
        both = differing(off_window, ppm(two), 0.08, 0.30)
        check(spot > 0 and both > spot * 1.5, f"a second finger gets its own spot ({both} pixels differ, one spot was {spot})")
        left = differing(off_window, ppm(gone), 0.08, 0.30)
        check(left == 0, f"ending the gesture takes both spots away ({left} pixels differ)")

        # The second finger moves (a SECOND_MOVE, sent with the first finger's next MOVE): its spot goes with it, down
        # to the blank bottom of the screen.
        low = 1500
        inst.say(f"touch down {x} {y}")
        inst.say(f"touch second-down {x2} {y2}")
        inst.say(f"touch move {x} {y} 1 {x2} {low}")
        time.sleep(0.4)
        moved = os.path.join(out, "moved.ppm")
        capture(moved)
        inst.say(f"touch up {x} {y}")
        time.sleep(0.6)
        below = differing(off_window, ppm(moved), 0.75, 0.95)
        check(below > 50, f"a moving second finger takes its spot along ({below} pixels differ where it went)")

        # The first finger lifts alone: only its spot goes. The other's stays until it lifts too.
        inst.say(f"touch down {x} {y}")
        inst.say(f"touch second-down {x2} {low} 1")
        time.sleep(0.4)
        inst.say(f"touch second-up {x} {y} 0")
        time.sleep(0.6)
        alone = os.path.join(out, "alone.ppm")
        capture(alone)
        inst.say(f"touch up {x2} {low} 1")
        time.sleep(0.6)
        none = os.path.join(out, "alone-after.ppm")
        capture(none)
        top, below = (differing(off_window, ppm(alone), *band) for band in ((0.08, 0.30), (0.75, 0.95)))
        check(top == 0 and below > 50, f"the first finger's release leaves the second's spot ({top} pixels differ at the first, {below} at the second)")
        left = differing(off_window, ppm(none), 0.75, 0.95)
        check(left == 0, f"the second finger's release, the last, takes its spot away ({left} pixels differ)")

        # One finger after that: its release fades only its own spot. A lifted second finger's spot must not flash
        # again where it was. The capture must fall in the 0.15 s fade, which shows as the tap's own spot: tried again
        # until it does.
        fading = os.path.join(out, "fading.ppm")
        own = ghost = 0
        for _ in range(5):
            inst.say(f"touch down {x} {y}")
            time.sleep(0.4)
            inst.say(f"touch up {x} {y}")
            inst.say(f"wshot {fading}")
            time.sleep(0.6)
            own = differing(off_window, ppm(fading), 0.08, 0.30)
            ghost = differing(off_window, ppm(fading), 0.75, 0.95)  # where the second finger was lifted
            if own > 0:
                break
        check(own > 0 and ghost == 0,
              f"a later one-finger tap shows no spot of a finger already lifted ({ghost} pixels differ there, {own} fading at the tap)")

        # A second finger that is not down moves: the app gets no such event, so no spot either.
        inst.say(f"touch down {x} {y}")
        inst.say(f"touch move {x} {y} 1 {x2} {low}")
        time.sleep(0.4)
        stray = os.path.join(out, "stray.ppm")
        capture(stray)
        inst.say(f"touch up {x} {y}")
        time.sleep(0.6)
        below = differing(off_window, ppm(stray), 0.75, 0.95)
        check(below == 0, f"a move of a second finger that is not down shows no spot ({below} pixels differ there)")

        # Fingers that lift while the app is in the background take their spots away: the home screen is then the one
        # captured with no finger. Each is held first, to see that its spot was there to be left behind.
        home = os.path.join(out, "home.ppm")
        inst.say("home")
        time.sleep(1.0)
        capture(home)
        inst.say("resume")
        time.sleep(1.0)
        for what, second, lift, (top, bottom) in (
                ("a cancelled touch", False, f"touch cancel {x} {y}", (0.08, 0.30)),
                ("a second finger's release", True, f"touch second-up {x2} {low}", (0.75, 0.95))):
            inst.say(f"touch down {x} {y}")
            if second:
                inst.say(f"touch second-down {x2} {low}")
            time.sleep(0.4)
            inst.say("home")
            time.sleep(1.0)
            held_home, lifted = os.path.join(out, "home-held.ppm"), os.path.join(out, "home-lifted.ppm")
            capture(held_home)
            inst.say(lift)
            time.sleep(0.6)
            capture(lifted)
            was = differing(ppm(home), ppm(held_home), top, bottom)
            left = differing(ppm(home), ppm(lifted), top, bottom)
            check(was > 50 and left == 0,
                  f"{what} while the app is in the background takes its spot away ({was} pixels differ before it, {left} after)")
            inst.say(f"touch cancel {x} {y}")
            inst.say("resume")
            time.sleep(1.0)
    finally:
        inst.quit()


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith("-"):
        sys.exit(__doc__.strip().splitlines()[2])
    if "--apksim" in sys.argv[2:-1]:
        apksim[:] = shlex.split(sys.argv[sys.argv.index("--apksim") + 1])
    apk = os.path.abspath(sys.argv[1])
    out = tempfile.mkdtemp(prefix="show-taps-")
    headless(apk, out)
    if "--window" in sys.argv[2:]:
        window(apk, out)
    print("PASS" if not failures else f"FAIL: {len(failures)} check(s), logs in {out}")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
