#!/usr/bin/env python3
"""H.264 over WebRTC in a running instance of testapks/composeapp's webrtc module, over --control.
  webrtc-check.py PORT --shots APP_DIR HOST_DIR [--url webrtc://whep?url=...] [--seconds N] [--decoder NAME]
The app plays the stream of a second peer connection of its own, or with --url a WHEP server's, stretched over the
window. The stream must be the module's pattern (make-clip.sh): red, green, blue and yellow quarters with a white square
moving along the top edge. Checks libwebrtc's own decoded-frame count going up with H.264 from --decoder, no decode
errors, the four colours in two screenshots, and the square in another place in the second. APP_DIR is HOST_DIR as the app sees it.
Exit 1 with the reason on the first failure."""
import argparse, os, re, socket, struct, sys, time, zlib

ap = argparse.ArgumentParser()
ap.add_argument("port", type=int)
ap.add_argument("--shots", nargs=2, required=True, metavar=("APP_DIR", "HOST_DIR"))
ap.add_argument("--url")
ap.add_argument("--seconds", type=float, default=2)
ap.add_argument("--decoder", default="apksim")
args = ap.parse_args()

sock = socket.create_connection(("127.0.0.1", args.port), timeout=60)
io = sock.makefile("rw")


def cmd(c):
    io.write(c + "\n"); io.flush()
    return io.readline().strip()


def fail(msg):
    print("webrtc-check: " + msg, file=sys.stderr); sys.exit(1)


def status():
    m = re.search(r'text="(ice=[^"]*)"', cmd("nodes"))
    text = m.group(1) if m else ""
    n = re.search(r"framesDecoded=(\d+)", text)
    return text, int(n.group(1)) if n else 0


def png(path):
    """(width, height, pixel(x, y)) of an 8-bit RGB or RGBA PNG."""
    data = open(path, "rb").read()
    at, idat = 8, b""
    while at < len(data):
        n, kind = struct.unpack(">I4s", data[at:at + 8])
        body = data[at + 8:at + 8 + n]
        if kind == b"IHDR":
            w, h, depth, colour = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            idat += body
        at += 12 + n
    if depth != 8 or colour not in (2, 6):
        fail(f"{path}: not an 8-bit RGB(A) PNG")
    bpp = 4 if colour == 6 else 3
    raw, stride, rows, prev = zlib.decompress(idat), w * bpp, [], bytearray(w * bpp)
    for y in range(h):
        f, row = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride) if f else ():
            a, b = row[i - bpp] if i >= bpp else 0, prev[i]
            if f == 1: p = a
            elif f == 2: p = b
            elif f == 3: p = (a + b) // 2
            else:
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                p = a if pa <= pb and pa <= pc else b if pb <= pc else c
            row[i] = (row[i] + p) & 255
        rows.append(row); prev = row
    return w, h, lambda x, y: tuple(rows[y][x * bpp:x * bpp + 3])


def picture(name):
    """Checks the quarters of a screenshot; the white square's place along the top, 0..1."""
    cmd(f"shot {args.shots[0]}/{name}")
    w, h, px = png(os.path.join(args.shots[1], name))
    for label, x, y, want in (("red", .25, .3, (255, 0, 0)), ("green", .75, .3, (0, 255, 0)),
                              ("blue", .25, .7, (0, 0, 255)), ("yellow", .75, .7, (255, 255, 0))):
        got = px(int(w * x), int(h * y))
        if any(abs(a - b) > 24 for a, b in zip(got, want)):
            fail(f"{name}: the {label} quarter is {got}; {status()[0]}; {cmd('video')}")
    white = [x for x in range(w) if min(px(x, int(h * .055))) > 200]
    if not white:
        fail(f"{name}: no white square along the top")
    return sum(white) / len(white) / w


if args.url:
    print(cmd("open " + args.url))
    time.sleep(2)
deadline = time.time() + 40
while True:
    text, first = status()
    if first >= 5: break
    if time.time() > deadline:
        fail(f"no H.264 frames decoded: {text or 'no status'}; {cmd('video')}")
    time.sleep(0.5)
began = time.time()
time.sleep(args.seconds)
places = [picture("webrtc-1.png")]
for _ in range(5):  # two shots may meet the same frame of the clip's loop
    time.sleep(0.37)
    places.append(picture("webrtc-2.png"))
    if abs(places[-1] - places[0]) > 0.02: break
else:
    fail(f"the picture does not move: the square stayed at {places}")
text, last = status()
fps = (last - first) / (time.time() - began)
print(f"{text}; {fps:.1f} frames a second; square at " + ", ".join(f"{p:.2f}" for p in places))
if "codec=video/H264" not in text or args.decoder not in text:
    fail("not H.264 from apksim's decoder: " + text)
if fps < 5:
    fail(f"only {fps:.1f} frames a second")
counts = cmd("video")
if not re.search(r"decodeErrors=0 ", counts):
    fail("decode errors: " + counts)
