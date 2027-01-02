"""Runs an app in the Linux iOS runner and drives it over the control channel (docs/internals/ios-protocol.md).

An app's test is apps/<Name>/check.py with a function `check(app)`; tests/run.py finds and runs them. In it:

    app.tap_text("Add")                 taps the node with that text (app.tap(x, y) for device pixels)
    app.wait_text("3 items")            waits until a node shows it; app.no_text("Loading") until none does
    app.cmd("type hello")               any control command; fails the test on an `error:` or `unknown command` reply
    app.nodes()                         [Node(text, desc, id, role, rect)]
    app.pixel(x, y), app.region(...)    colours of a fresh screenshot
    app.shot("after-add")               keeps a screenshot as build/shots/<Name>-after-add.png
    app.relaunch()                      quits and starts again with the same data
    GAPS = {"function CGFoo"}           module-level: gaps the app is known to hit; any other gap fails the test
    OWN_CRASHES = ["-[Foo bar:]"]       module-level: methods of the app that crash on a device too; tests/monkey.py lets it end in one
    ARGS = ["--locale", "de_DE"]        module-level: extra runner options
"""
import os
import pathlib
import re
import signal
import socket
import struct
import subprocess
import tempfile
import threading
import time
import weakref
import zlib
from collections import namedtuple

HERE = pathlib.Path(__file__).resolve().parent.parent
OUT = pathlib.Path(os.environ.get("APKSIM_IOS_BUILD", HERE / "build"))
# Installed next to the runner in the image, below build/ in a checkout.
RUNNER = pathlib.Path(os.environ.get("APKSIM_IOS_RUNNER", OUT / "apksim-ios-linux"))
SLOW = float(os.environ.get("APKSIM_TEST_SLOW", "1"))  # multiplies every wait: emulation on a busy machine
os.environ.setdefault("APKSIM_COMMAND_SECONDS", str(60 * SLOW))  # that a command may take in the runner
MAX_MB = 1500  # of memory that an app may use here
Node = namedtuple("Node", "text desc id role rect line")


class Failure(AssertionError):
    pass


def read_png(data):
    """8-bit RGB or RGBA PNG to (width, height, channels, rows)."""
    if data != read_png.last[0]:  # several looks at one screen
        read_png.last = data, decode_png(data)
    return read_png.last[1]


read_png.last = None, None


def decode_png(data):
    pos, idat = 8, b""
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, color = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    ch = {2: 3, 6: 4}[color]
    raw, rows, prev = zlib.decompress(idat), [], bytes(w * ch)
    size = w * ch
    low, high = (int.from_bytes(bytes([b]) * size, "little") for b in (0x7F, 0x80))

    def add(a, b):  # byte by byte, a row at a time: a loop over the bytes takes most of a test's time under emulation
        return ((a & low) + (b & low)) ^ ((a ^ b) & high)

    for y in range(h):
        f, row = raw[y * (size + 1)], bytearray(raw[y * (size + 1) + 1:(y + 1) * (size + 1)])
        if f == 1:  # the sum of all before: twice as many with each step
            x, shift = int.from_bytes(row, "little"), ch * 8
            while shift < size * 8:
                x = add(x, (x << shift) & (low | high))
                shift *= 2
            row = x.to_bytes(size, "little")
        elif f == 2:
            row = add(int.from_bytes(row, "little"), int.from_bytes(prev, "little")).to_bytes(size, "little")
        elif f == 3:
            for i in range(len(row)):
                row[i] = (row[i] + ((row[i - ch] if i >= ch else 0) + prev[i]) // 2) & 255
        elif f == 4:
            for i in range(len(row)):
                a, b, c = (row[i - ch] if i >= ch else 0), prev[i], (prev[i - ch] if i >= ch else 0)
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(bytes(row))
        prev = row
    return w, h, ch, rows


def end_apps_with_us():
    """A test run that is stopped would leave its apps running."""
    def stop(signum, _):
        for app in list(App.live):
            app.proc.kill()
        os._exit(128 + signum)
    for s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(s, stop)


class App:
    live = weakref.WeakSet()

    def __init__(self, ipa, name=None, args=(), data=None, env=None, exits=False):
        """exits: the app's main returns by itself, so there is nothing to connect to: see wait_exit."""
        self.ipa, self.name, self.args = pathlib.Path(ipa), name or pathlib.Path(ipa).stem, list(args)
        self.tmp = tempfile.TemporaryDirectory(prefix="apksim-ios-")
        self.data = pathlib.Path(data or self.tmp.name) / "data"
        self.env = {**os.environ, **(env or {})}
        self.log, self.proc, self.sock, self.exits = [], None, None, exits
        try:
            self.launch()
        except BaseException as e:
            self.close()
            raise Failure(f"while it launched: {e}\n{self.tail(20)}") if isinstance(e, Failure) else e

    def launch(self, *extra):
        start = time.time()
        self.proc = subprocess.Popen(
            [RUNNER, "--control", "auto", "--state", self.tmp.name + "/state", "--data", self.data, *self.args, *extra, self.ipa],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env=self.env)
        port, ready = [], threading.Event()

        def read(proc):
            for line in proc.stdout:
                self.log.append(line.rstrip("\n"))
                m = re.match(r"\[apksim\] control port (\d+)", line)
                if m:
                    port.append(int(m[1]))
                    ready.set()
            ready.set()
        App.live.add(self)
        self.ended = False  # as the check wanted
        self.reader = threading.Thread(target=read, args=(self.proc,), daemon=True)
        self.reader.start()
        threading.Thread(target=self.watch_memory, args=(self.proc,), daemon=True).start()
        if self.exits:
            return
        if not ready.wait(60 * SLOW) or not port:
            raise Failure("the runner did not start")
        self.sock = socket.create_connection(("127.0.0.1", port[0]), timeout=90 * SLOW)
        self.file = self.sock.makefile("rw", encoding="utf-8", newline="\n")
        self.settle(20000)
        self.launch_seconds = time.time() - start

    def watch_memory(self, proc):
        """Ends an app that grows without end, before it takes the machine with it. SIGABRT makes it print where it is."""
        while proc.poll() is None:
            try:
                rss = int(re.search(r"RssAnon:\s+(\d+)", pathlib.Path(f"/proc/{proc.pid}/status").read_text())[1]) >> 10
            except (OSError, TypeError):
                return
            if rss > MAX_MB:
                self.log.append(f"(the app uses {rss} MB: ended, see where in the lines that follow)")
                proc.send_signal(signal.SIGABRT)
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                return
            time.sleep(0.25)

    def tail(self, n=60):
        return "\n".join(self.log[-n:])

    # ---- Commands ----
    def raw(self, line):
        try:
            self.file.write(line + "\n")
            self.file.flush()
            reply = self.file.readline()
        except OSError as e:
            reply = ""
            self.log.append(f"(control channel: {e})")
        if not reply:
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                pass
            time.sleep(0.2)
            raise Failure(f"the app ended (status {self.proc.poll()}) during `{line}`:\n{self.tail()}")
        return reply.rstrip("\n")

    def cmd(self, line):
        r = self.raw(line)
        if r.startswith(("error", "unknown command", "not found")):
            raise Failure(f"`{line}` answered: {r}")
        return r

    def settle(self, max_ms=10000):
        return self.cmd(f"settle {int(max_ms * SLOW)}")

    def nodes(self):
        out = []
        for line in re.findall(r'(?:[^";]|"(?:[^"\\]|\\.)*"|;(?! ))+', self.raw("nodes")):  # parted by "; ", which texts may hold too
            m = re.search(r"\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\]", line)
            if not m:
                continue

            def field(k):
                v = re.search(k + r'="((?:[^"\\]|\\.)*)"', line)
                return v[1].replace('\\"', '"') if v else ""
            out.append(Node(field("text"), field("desc"), field(r"\bid"), field("role"), tuple(map(int, m.groups())), line))
        return out

    def find(self, text):
        """The first node whose text or label is `text` (a string, or a compiled pattern)."""
        nodes = self.nodes()
        for n in nodes:
            for t in (n.text, n.desc):
                if t and (text.search(t) if hasattr(text, "search") else t == text):
                    return n
        if hasattr(text, "search"):
            return None
        # A control's value stands behind its label, `Sounds (1)`, and `tap-text` finds it by the label alone.
        return next((n for n in nodes if n.desc and n.desc.startswith(text + " (") and n.desc.endswith(")")), None)

    def wait_for(self, what, f, seconds=10):
        end = time.time() + seconds * SLOW
        while True:
            v = f()
            if v:
                return v
            if time.time() > end:
                self.keep("failed")
                raise Failure(f"waited {seconds} s for {what}; on screen: " + ", ".join(repr(n.text or n.desc) for n in self.nodes() if n.text or n.desc))
            time.sleep(0.05)

    def wait_text(self, text, seconds=10):
        return self.wait_for(f"{text!r}", lambda: self.find(text), seconds)

    def no_text(self, text, seconds=10):
        return self.wait_for(f"no {text!r}", lambda: not self.find(text), seconds)

    def tap(self, x, y):
        self.cmd(f"tap {int(x)} {int(y)}")
        self.settle()

    def tap_text(self, text):
        self.wait_text(text)
        self.settle()  # what is still on its way in takes no touch, on iOS neither
        self.cmd(f"tap-text {text}")
        self.settle()

    def tap_node(self, node):
        a, b, c, d = node.rect
        self.tap((a + c) / 2, (b + d) / 2)

    def type(self, text):
        self.cmd(f"type {text}")
        self.settle()

    def expect(self, ok, what):
        if not ok:
            if not self.exits:
                self.keep("failed")
            raise Failure(what)

    # ---- Pixels ----
    def screenshot(self):
        p = pathlib.Path(self.tmp.name) / "shot.png"
        self.cmd(f"shot {p}")
        return p.read_bytes()

    def keep(self, label):
        try:
            d = OUT / "shots"
            d.mkdir(parents=True, exist_ok=True)
            (d / f"{self.name}-{label}.png").write_bytes(self.screenshot())
        except (Failure, OSError, ValueError):
            pass
    shot = keep

    def pixels(self):
        return read_png(self.screenshot())

    def pixel(self, x, y):
        w, h, ch, rows = self.pixels()
        return tuple(rows[int(y)][int(x) * ch:int(x) * ch + 3])

    def region(self, x1, y1, x2, y2):
        """Colour -> count of the pixels in a rectangle."""
        w, h, ch, rows = self.pixels()
        out = {}
        for y in range(max(0, int(y1)), min(h, int(y2))):
            for x in range(max(0, int(x1)), min(w, int(x2))):
                c = tuple(rows[y][x * ch:x * ch + 3])
                out[c] = out.get(c, 0) + 1
        return out

    def counts(self):
        """How much the runner has done of each kind of work so far: `counts` in README.md."""
        return {k: int(n) for k, n in (p.split("=") for p in self.cmd("counts").split())}

    # ---- End ----
    def gaps(self):
        """What the app used and the runner does not implement, in this launch and in the earlier ones; also after its end."""
        return {line.split("gap: ", 1)[1] for line in self.log if "[apksim] gap: " in line}

    def quit(self):
        self.cmd("quit")
        try:
            status = self.proc.wait(15 * SLOW)
        except subprocess.TimeoutExpired:
            raise Failure("the runner did not end after `quit`")
        self.reader.join(5)
        self.ended = True
        if status != 0:
            raise Failure(f"status {status} after `quit`:\n{self.tail()}")

    def wait_exit(self, status, seconds):
        try:
            got = self.proc.wait(seconds * SLOW)
        except subprocess.TimeoutExpired:
            raise Failure(f"still running after {seconds} s:\n{self.tail()}")
        self.reader.join(5)
        self.ended = True
        if got != status:
            raise Failure(f"ended with status {got} instead of {status}:\n{self.tail()}")

    def relaunch(self, *extra):
        self.quit()
        self.launch(*extra)

    def close(self):
        if self.proc and self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()
        self.tmp.cleanup()
