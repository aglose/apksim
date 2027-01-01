#!/usr/bin/env python3
"""Still frames on a running instance's H.264 frame stream (`stream Q h264 KBPS still`, docs/serve.md "Stream"), over
--control: once the screen settles, after the last H.264 frame of it, a frame flagged 2 at offset 20 carries the same
pixels as a PNG. Checks that it comes, that it is exactly the screen (`shot`: every pixel the same, PSNR infinite), that
motion afterwards goes on with H.264 delta frames (no keyframe), and that a stream that did not ask never gets one.
Prints the stills' encode time and size per screen.

    still-frame-check.py PORT [--shots INSTANCE_DIR LOCAL_DIR]

--shots: where the instance writes `shot` files and where this script reads them (a container's /work and the host
folder mounted there); by default this machine's temporary folder for both. Standard library only (PNG decoded with
zlib), so it runs where serve-check.py does."""
import argparse, math, os, socket, struct, sys, tempfile, threading, time, zlib

ap = argparse.ArgumentParser()
ap.add_argument("port", type=int)
ap.add_argument("--shots", nargs=2, metavar=("INSTANCE_DIR", "LOCAL_DIR"))
a = ap.parse_args()
remote_dir, local_dir = a.shots if a.shots else (tempfile.mkdtemp(prefix="still-check-"),) * 2
fails = 0


def check(ok, what):
    global fails
    print(("ok  " if ok else "FAIL"), what, flush=True)
    fails += not ok


def png_rgb(data):
    """(w, h, RGB bytes) of an 8-bit, non-interlaced RGB or RGBA PNG (what Skia writes)."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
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


def psnr(x, y):
    if x == y:  # the usual case, at C speed
        return math.inf
    se = sum((p - q) ** 2 for p, q in zip(x, y))
    return math.inf if se == 0 else 10 * math.log10(255 ** 2 * len(x) / se)


ctl = socket.create_connection(("127.0.0.1", a.port), timeout=60)
cf = ctl.makefile("rw")


def cmd(c):
    cf.write(c + "\n")
    cf.flush()
    return cf.readline().strip()


class Stream:
    """A frame stream; frames as (arrival, flag, header w, header h, encode ms, payload after the flag)."""

    def __init__(self, ask):
        self.s = socket.create_connection(("127.0.0.1", a.port))
        self.f = self.s.makefile("rb")
        self.s.sendall(ask.encode() + b"\n")
        self.answer = self.f.readline().strip().decode()
        self.frames = []
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        while True:
            n = self.f.read(4)
            if len(n) < 4:
                return
            n = struct.unpack(">i", n)[0]
            b = self.f.read(n)
            if n < 21 or len(b) < n:
                return
            w, h, _, enc = struct.unpack(">iiqi", b[:20])
            self.frames.append((time.time(), b[20], w, h, enc / 1000, b[21:]))

    def close(self):
        self.s.shutdown(socket.SHUT_RDWR)
        self.s.close()


# No bars in these streams (apksim serve's ask for them): the still is then the app's own pixels, which `shot` saves.
still = Stream("stream 80 h264 4000 still")
plain = Stream("stream 80 h264 4000")
if still.answer != "ok stream h264":
    print(f"skipped: no H.264 encoder here ({still.answer})")
    sys.exit(0)


def wait_still(n0, seconds=4.0):
    end = time.time() + seconds
    while time.time() < end:
        if any(f[1] == 2 for f in still.frames[n0:]):
            return True
        time.sleep(0.05)
    return False


def quiet(seconds=1.0, limit=10.0):
    """Waits until no frame has come for `seconds` (at most `limit`): the stream's first screen, its refinements and
    its still (or the last step's) have all come, so the next step's frames are its own."""
    end = time.time() + limit
    while time.time() < end:
        if still.frames and time.time() - still.frames[-1][0] >= seconds:
            return
        time.sleep(0.1)


results = []
for name, tap in (("home", "tap 130 1690"), ("settings", "tap 515 1690"), ("trips", "tap 300 1690")):
    quiet()  # the stream's first screen settles (with a still of its own) before the first tap
    n0 = len(still.frames)
    cmd(tap)
    got = wait_still(n0)
    time.sleep(0.5)  # nothing more should come: the still is the last frame of a settled screen
    after = still.frames[n0:]
    flags = [f[1] for f in after]
    check(got, f"{name}: a still frame after the screen settled (flags {flags})")
    if not got:
        continue
    check(flags[-1] == 2 and flags.count(2) == 1, f"{name}: one still, after the last H.264 frame")
    t0 = [f[0] for f in after if f[1] != 2]
    st = [f for f in after if f[1] == 2][-1]
    shot = f"still-check-{name}.png"
    print("    ", cmd(f"shot {remote_dir}/{shot}"))
    w, h, rgb = png_rgb(st[5])
    sw, sh, srgb = png_rgb(open(os.path.join(local_dir, shot), "rb").read())
    check((w, h) == (sw, sh) == (st[2] & 0xFFFF, st[3] & 0xFFFF), f"{name}: the still is the screen's size ({w}x{h}, shot {sw}x{sh})")
    p = psnr(rgb, srgb) if (w, h) == (sw, sh) else 0
    check(p == math.inf, f"{name}: the still is exactly the screen (PSNR {p:.2f} dB against shot)")
    vid = sum(len(f[5]) + 1 for f in after if f[1] != 2)
    results.append((name, st[4], len(st[5]), vid))
    print(f"     {name}: still {len(st[5]) / 1024:.0f} KB, encoded in {st[4]:.1f} ms (off the H.264 thread); the "
          f"{len(t0)} H.264 frames of the change {vid / 1024:.0f} KB")

# Motion after a still: the H.264 chain goes on with delta frames, no keyframe (a still is outside it). The Home tab's
# transition.
quiet()
n0 = len(still.frames)
cmd("tap 130 1690")
wait_still(n0)
time.sleep(0.5)
moved = [f[1] for f in still.frames[n0:]]
video = [x for x in moved if x != 2]
check(len(video) >= 3 and 1 not in video, f"motion after a still: H.264 delta frames, no keyframe ({len(video)} frames, flags {moved[:12]}...)")
check(bool(moved) and moved[-1] == 2, "and a still again once it settles")

# A stream that did not ask never gets one.
check(len(plain.frames) > 5 and not any(f[1] == 2 for f in plain.frames),
      f"a stream without `still` got no still frame ({len(plain.frames)} frames)")
# The still thread ends when the last stream that wants stills goes; a new one starts it again.
still.close()
time.sleep(1.0)
still = Stream("stream 80 h264 4000 still")
quiet()
n0 = len(still.frames)
cmd("tap 515 1690")
check(wait_still(n0), "a still again on a stream opened after the last still stream closed (the thread restarts)")
still.close()
plain.close()
for name, ms, size, vid in results:
    print(f"RESULT-STILL {name} encodeMs={ms:.1f} bytes={size} h264Bytes={vid}")
sys.exit(1 if fails else 0)
