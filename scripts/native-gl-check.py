#!/usr/bin/env python3
"""Native EGL in a running instance (native/nativegl.c, native.md "Native EGL"): the test app's `apksim://nativegl`
screen, where a native thread renders into a SurfaceView through ANativeWindow_fromSurface, eglCreateWindowSurface and
eglSwapBuffers, and a TextureView is drawn once with ANativeWindow_lock (testapks/loader-fixture/eglfixture.c). Checks
that frames keep coming at the display's pace, that `shot` shows both pictures the right way up and in the right
colours (the SurfaceView's though its alpha is 0; and the same two pictures drawn with lockCanvas and lockHardwareCanvas,
`apksim://nativegl?draw=canvas` and `?draw=hardware`: these need no GLES library), that a view drawn by native code and by a Canvas right after
each other shows the one that came last, whichever it was (`?draw=both`), that the window has the format of the
view's holder, that the EGL surface follows its window when the screen is rotated (the activity handles the change itself, as
a Flutter activity does), that the screen opens again after `back` (the surface destroyed, a new one made), and that the
instance quits with no crash.

    native-gl-check.py [APP.apk] [--port N] [--require]

An Apple Silicon Mac with a GLES library (ANGLE: the Android SDK's emulator, work/runtime/gles or APKSIM_GLES_DIR) only:
anywhere else native code has no EGL, the screen says so, and this prints "skipped" and exits 0 (1 with --require).
NativeEglTest checks the same functions in a test run. Standard library only."""
import argparse, os, re, socket, struct, subprocess, sys, tempfile, time, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ap = argparse.ArgumentParser()
ap.add_argument("apk", nargs="?", default=str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
ap.add_argument("--port", type=int, default=7461)
ap.add_argument("--require", action="store_true")
a = ap.parse_args()
fails = 0


def check(ok, what):
    global fails
    print(("ok  " if ok else "FAIL"), what, flush=True)
    fails += not ok


def command(line, timeout=60):
    with socket.create_connection(("127.0.0.1", a.port), timeout=timeout) as conn:
        conn.sendall((line + "\n").encode())
        return conn.makefile().readline().strip()


def wait_for(read, accept, timeout=40):
    deadline = time.monotonic() + timeout
    while True:
        value = read()
        if accept(value) or time.monotonic() > deadline:
            return value
        time.sleep(.2)


def png_rgb(data):
    """(w, h, RGB bytes) of an 8-bit, non-interlaced RGB or RGBA PNG (what Skia writes)."""
    i, idat = 8, []
    while i < len(data):
        n, t = struct.unpack(">I4s", data[i:i + 8])
        body = data[i + 8:i + 8 + n]
        i += 12 + n
        if t == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif t == b"IDAT":
            idat.append(body)
    if depth != 8 or interlace or ctype not in (2, 6):
        raise ValueError(f"unexpected PNG (depth {depth}, colour type {ctype}, interlace {interlace})")
    ch = 4 if ctype == 6 else 3
    raw, stride = zlib.decompress(b"".join(idat)), w * ch
    out, prev, p = bytearray(), bytearray(stride), 0
    for _ in range(h):
        f, line = raw[p], bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        if f == 1:
            for x in range(ch, stride):
                line[x] = (line[x] + line[x - ch]) & 255
        elif f == 2:
            line = bytearray((u + v) & 255 for u, v in zip(line, prev))
        elif f == 3:
            for x in range(stride):
                line[x] = (line[x] + ((line[x - ch] if x >= ch else 0) + prev[x]) // 2) & 255
        elif f == 4:
            for x in range(stride):
                l, u, ul = (line[x - ch] if x >= ch else 0), prev[x], (prev[x - ch] if x >= ch else 0)
                pa, pb, pc = abs(u - ul), abs(l - ul), abs(l + u - 2 * ul)
                line[x] = (line[x] + (l if pa <= pb and pa <= pc else u if pb <= pc else ul)) & 255
        out += line
        prev = line
    if ch == 4:
        del out[3::4]
    return w, h, bytes(out)


RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)


def near(p, want):
    return all(abs(x - y) <= 12 for x, y in zip(p, want))


def frames():
    m = re.search(r'text="(?:native: frames (\d+) format|canvas: frames (\d+)")', command("nodes"))
    return int(m[1] or m[2]) if m else -1


def formats():
    """The format of the window the thread renders into through EGL, and the one its Surface had before."""
    m = re.search(r'text="native: frames \d+ format (-?\d+) own (-?\d+)"', command("nodes"))
    return (int(m[1]), int(m[2])) if m else None


def views():
    """{class: (x, y, w, h)} of the SurfaceView and the TextureView, from `viewtree`."""
    tree = command("viewtree")
    return {m[1]: tuple(int(v) for v in m.groups()[1:])
            for m in re.finditer(r"(SurfaceView|TextureView)[^;]*?@(-?\d+),(-?\d+) (\d+)x(\d+)", tree)}


def pictures(scratch, name):
    """Whether `shot` shows the render thread's picture in the SurfaceView and the software one in the TextureView."""
    shot = scratch / f"{name}.png"
    command(f"shot {shot}")
    w, h, rgb = png_rgb(shot.read_bytes())
    at = lambda x, y: tuple(rgb[(y * w + x) * 3:(y * w + x) * 3 + 3])
    found = views()
    check("SurfaceView" in found and "TextureView" in found, f"{name}: both views are laid out ({found})")
    if len(found) < 2:
        return
    x, y, vw, vh = found["SurfaceView"]
    got = [at(x + vw // 4, y + vh // 4), at(x + vw * 3 // 4, y + vh // 4), at(x + vw // 4, y + vh * 5 // 8), at(x + vw * 3 // 4, y + vh * 5 // 8)]
    check(near(got[0], RED) and all(near(g, BLUE) for g in got[1:]),
          f"{name}: the SurfaceView ({vw}x{vh}) is blue with its top left quarter red, the right way up ({got})")
    bar = sum(near(at(x + i, y + vh * 15 // 16), WHITE) for i in range(vw))
    check(4 <= bar <= 16, f"{name}: the moving white bar is in the bottom eighth, 8 px wide in a surface of the view's size ({bar} px)")
    x, y, vw, vh = found["TextureView"]
    got = [at(x + vw // 4, y + vh // 4), at(x + vw * 3 // 4, y + vh // 4), at(x + vw // 4, y + vh * 3 // 4), at(x + vw * 3 // 4, y + vh * 3 // 4)]
    check(near(got[0], RED) and all(near(g, GREEN) for g in got[1:]),
          f"{name}: the TextureView shows the picture drawn once, green with its top left quarter red ({got})")


def lone(scratch, name, want):
    """Whether each view shows the picture drawn last: its colour, with the top left quarter red."""
    shot = scratch / f"{name}.png"
    command(f"shot {shot}")
    w, h, rgb = png_rgb(shot.read_bytes())
    found = views()
    for view, back in want.items():
        x, y, vw, vh = found.get(view, (0, 0, 8, 8))
        got = [rgb[(at * w + x + dx) * 3:(at * w + x + dx) * 3 + 3] for at in (y + vh // 4, y + vh * 3 // 4) for dx in (vw // 4, vw * 3 // 4)]
        check(near(got[0], RED) and all(near(g, back) for g in got[1:]), f"{name}: the {view} shows what was drawn last ({[tuple(g) for g in got]})")


def main():
    scratch = Path(tempfile.mkdtemp(prefix="native-gl-check-", dir=ROOT / "work" if (ROOT / "work").is_dir() else None))
    log = scratch / "instance.log"
    env = dict(os.environ, APKSIM_STANDBY="0")
    with log.open("w") as stream:
        p = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--control", str(a.port), a.apk], env=env, stdout=stream, stderr=stream)
    try:
        def up():
            if p.poll() is not None:
                raise SystemExit(f"the instance ended: {log.read_text()[-2000:]}")
            try:
                return command("ping", timeout=5)
            except OSError:
                return ""
        if wait_for(up, lambda s: s == "pong", timeout=120) != "pong":
            raise SystemExit("the instance did not answer on its control port")
        for draw in ("canvas", "hardware"):
            command(f"open apksim://nativegl?draw={draw}")
            wait_for(frames, lambda n: n >= 30, timeout=15)
            check(frames() >= 30, f"{draw}: a thread draws with the SurfaceHolder's Canvas ({command('nodes')[:200]})")
            pictures(scratch, draw)
            command("back")
            wait_for(lambda: command("activity"), lambda s: "NativeSurfaceActivity" not in s)
        command("open apksim://nativegl?draw=both")
        label = wait_for(lambda: command("nodes"), lambda s: "both: " in s)
        check("both: ok" in label, f"native code and a Canvas draw the same views ({label[:200]})")
        lone(scratch, "both", {"SurfaceView": GREEN, "TextureView": BLUE})
        command("back")
        wait_for(lambda: command("activity"), lambda s: "NativeSurfaceActivity" not in s)
        command("open apksim://nativegl")
        label = wait_for(lambda: command("nodes"), lambda s: "native: frames" in s or "native: failed" in s)
        if "native: frames" not in label and "[apksim] native EGL: " not in log.read_text():
            print(f"skipped: native code has no EGL on this machine (no GLES library found, or not an Apple Silicon Mac): {label}")
            return 1 if a.require or fails else 0
        check("native: frames" in label, f"the render thread started ({label})")
        wait_for(frames, lambda n: n >= 30)
        first, t0 = frames(), time.monotonic()
        time.sleep(2)
        rate = (frames() - first) / (time.monotonic() - t0)
        check(rate >= 30, f"frames keep coming: {rate:.0f} a second")
        got = formats()
        check(got == (1, 4), f"the SurfaceView's window is RGB_565 (4) as its holder is by default, and its EGL config's RGBA_8888 (1) with a surface on it ({got})")
        pictures(scratch, "portrait")
        before = views().get("SurfaceView")
        command("rotate landscape")
        after = wait_for(lambda: views().get("SurfaceView"), lambda v: v is not None and v != before)
        check(after is not None and before is not None and after[2] > after[3] and before[2] < before[3],
              f"rotated: the SurfaceView went from {before} to {after}")
        n = frames()
        wait_for(frames, lambda m: m >= n + 30)
        check(frames() >= n + 30, "the same render thread keeps drawing after the rotation")
        pictures(scratch, "landscape")
        command("rotate portrait")
        wait_for(lambda: views().get("SurfaceView"), lambda v: v == before)
        command("back")
        wait_for(lambda: command("activity"), lambda s: "NativeSurfaceActivity" not in s)
        command("open apksim://nativegl")
        wait_for(frames, lambda m: m >= 30)
        check(frames() >= 30, "opened again after back: a new surface, a new render thread")
        pictures(scratch, "reopened")
        command("back")
        wait_for(lambda: command("activity"), lambda s: "NativeSurfaceActivity" not in s)
        command("open apksim://nativegl?translucent")
        wait_for(frames, lambda m: m >= 30)
        got = formats()
        check(got == (1, 1), f"a window made before SurfaceHolder.setFormat(TRANSLUCENT) has its format, RGBA_8888 (1) ({got})")
        stats = command("stats")
        print("    " + re.sub(r" data=\S+", "", stats))
        try:
            command("quit")
        except OSError:
            pass
        code = p.wait(timeout=60)
        text = log.read_text()
        check(code == 0 and "native crash" not in text, f"quit: exit {code}")
        if fails:
            print(text[-3000:])
        return 1 if fails else 0
    finally:
        if p.poll() is None:
            try:
                command("quit", timeout=5)
                p.wait(timeout=30)
            except Exception:
                p.terminate()


if __name__ == "__main__":
    sys.exit(main())
