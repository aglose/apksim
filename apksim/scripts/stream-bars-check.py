#!/usr/bin/env python3
"""The system bars in a frame stream that asks for them (`stream ... bars`: apksim serve and beam; issue 738), on a
running instance of the test app launched with --nav-bar buttons, over its --control port. Checks that the streamed
frame has the status bar and the three buttons where `shot` (the app's own pixels) has none, that they go when the app
hides the bars and come back when it shows them, and that the buttons act: Back leaves the screen, Home goes home.
Decodes the JPEG frames with macOS's sips. Usage: stream-bars-check.py PORT"""
import os, socket, struct, subprocess, sys, tempfile, threading, time

port = int(sys.argv[1])
tmp = tempfile.mkdtemp(prefix="stream-bars-")
fails = 0


def check(ok, what):
    global fails
    print(("ok  " if ok else "FAIL"), what)
    fails += not ok


ctl = socket.create_connection(("127.0.0.1", port), timeout=30)
cf = ctl.makefile("rw")


def cmd(c):
    cf.write(c + "\n")
    cf.flush()
    return cf.readline().strip()


frames = []
size = [0, 0]
st = socket.create_connection(("127.0.0.1", port))
sf = st.makefile("rb")


def reader():
    while True:
        h = sf.read(4)
        if len(h) < 4:
            return
        b = sf.read(struct.unpack(">i", h)[0])
        size[:] = struct.unpack(">ii", b[:8])
        frames.append(b[20:])


def bmp(path):
    """The pixels of an image file sips can read, as (w, h, rows of (r, g, b))."""
    out = path + ".bmp"
    subprocess.run(["sips", "-s", "format", "bmp", path, "--out", out], check=True, capture_output=True)
    d = open(out, "rb").read()
    off, w, h, bpp = struct.unpack_from("<I", d, 10)[0], *struct.unpack_from("<iiHH", d, 18)[:2], struct.unpack_from("<H", d, 28)[0]
    step = bpp // 8
    stride = (w * step + 3) & ~3
    rows = []
    for y in range(abs(h)):
        r = d[off + (abs(h) - 1 - y if h > 0 else y) * stride:][:w * step]
        rows.append([(r[i + 2], r[i + 1], r[i]) for i in range(0, w * step, step)])
    return w, abs(h), rows


def diff(a, b, y0, y1):
    """How many pixels of rows y0..y1 differ clearly (by more than 60 over the three channels) between two images: the
    bars' icons are thin strokes, and JPEG blurs the rest by a few levels."""
    n = 0
    for y in range(y0, y1):
        for p, q in zip(a[2][y], b[2][y]):
            n += abs(p[0] - q[0]) + abs(p[1] - q[1]) + abs(p[2] - q[2]) > 60
    return n


def compare(label):
    """The newest streamed frame against `shot`: how much differs in the top strip, the bottom strip and a strip of the
    app with no text in it (plain colour there on the test app's system bars screen)."""
    # A still screen sends no frames: the newest one, once the change has had time to come through, is the screen.
    time.sleep(2.5)
    jpg = os.path.join(tmp, label + ".jpg")
    open(jpg, "wb").write(frames[-1])
    png = os.path.join(tmp, label + ".png")
    cmd("shot " + png)
    a, b = bmp(jpg), bmp(png)
    h = a[1]
    return diff(a, b, 0, 48), diff(a, b, h - 96, h), diff(a, b, h // 6, h // 6 + 96)


print(cmd("open apksim://systembars"))
print(cmd("settle"))
st.sendall(b"stream 95 bars\n")
check(sf.readline().strip() == b"ok stream", "the stream answers ok")
threading.Thread(target=reader, daemon=True).start()

top, bottom, middle = compare("shown")
print(f"    pixels that differ from shot: status {top}, nav {bottom}, middle {middle}")
check(top > 150 and bottom > 150, "the frame has the status bar and the buttons that shot has not")
check(middle < 50, "the rest of the frame is the app's")
print("    sysbars:", cmd("sysbars"))

print(cmd("tap-text Hide bars"))
top, bottom, middle = compare("hidden")
print(f"    hidden: status {top}, nav {bottom}, middle {middle}; sysbars:", cmd("sysbars"))
check(top < 50 and bottom < 50, "the app hid the bars: the frame has none")

print(cmd("tap-text Show bars"))
top, bottom, middle = compare("again")
check(top > 150 and bottom > 150, "the app showed them again: so does the frame")

w, h = size
before = cmd("activity")
cmd(f"touch down {int(w * 0.3)} {h - 48}")
cmd(f"touch up {int(w * 0.3)} {h - 48}")
time.sleep(1.5)
after = cmd("activity")
print("    activity:", before, "->", after)
check("SystemBars" in before and "SystemBars" not in after, "Back in the bar leaves the screen")

frames.clear()
cmd(f"touch down {w // 2} {h - 48}")
cmd(f"touch up {w // 2} {h - 48}")
time.sleep(1.0)
bars = cmd("sysbars")
print("    sysbars:", bars)
check("hidden=home" in bars, "Home in the bar sends the app home")
check(len(frames) > 0, "the tab gets the home screen's frame")
print(cmd("resume"))
sys.exit(1 if fails else 0)
