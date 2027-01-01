#!/usr/bin/env python3
"""H.264 over WebRTC in a running instance of testapks/composeapp's webrtc module, over --control.
  webrtc-check.py PORT --shots APP_DIR HOST_DIR [--url webrtc://whep?url=...] [--seconds N] [--decoder NAME]
The app plays the stream of a second peer connection of its own, or with --url a WHEP server's, stretched over the
window. The stream must be the module's pattern (make-clip.sh): red, green, blue and yellow quarters with a white square
moving along the top edge. Checks libwebrtc's own decoded-frame count going up with H.264 from --decoder, no decode
errors, the four colours in two screenshots, and the square in another place in the second. APP_DIR is HOST_DIR as the app sees it.
Then, without --url, what libwebrtc's renderers make of a frame's rotation, mirroring and the layout's aspect ratio: on
webrtc://views (ViewsActivity) every view's points against where the picture's belong (an encoder's Surface too in an
instance with --gles on); that a frame being drawn is never over what the app draws after clearImage or releaseEglSurface, and that
frames for an encoder nobody empties are dropped; and the stream itself sent with a rotation of 90
into a mirrored SurfaceViewRenderer.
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


def close(got, want):
    return all(abs(a - b) <= 24 for a, b in zip(got, want))


def upright(u, v, rotation, mirror, flip):
    """The point of the picture as sent, 0..1, that is seen at u, v once it is turned clockwise and then mirrored."""
    if mirror: u = 1 - u
    if flip: v = 1 - v
    return {0: (u, v), 90: (v, 1 - u), 180: (1 - u, 1 - v), 270: (1 - v, u)}[rotation]


def still(x, y):
    """The colour of ViewsActivity's picture at x, y, 0..1, or None beside an edge."""
    x, y = x * 640 - 320, y * 360 - 180
    if any(abs(d) < 8 for d in (abs(max(abs(x), abs(y)) - 60), x, y)): return None
    if max(abs(x), abs(y)) < 60: return 255, 255, 255
    return (((255, 0, 0), (0, 255, 0)), ((0, 0, 255), (255, 255, 0)))[y > 0][x > 0]


def wrong(px, box, rotation, mirror, flip, cut):
    """The first point of a view in [box] that is not the picture's, or None. [cut]: to the view's shape, else stretched."""
    left, top, w, h = box
    keep_x = keep_y = 1
    if cut:
        frame, shape = (9 / 16 if rotation % 180 else 16 / 9), w / h
        if frame > shape: keep_x = shape / frame
        else: keep_y = frame / shape
    seen = set()
    for row in range(24):
        for column in range(24):
            u, v = (column + .5) / 24, (row + .5) / 24
            want = still(*upright((u - .5) * keep_x + .5, (v - .5) * keep_y + .5, rotation, mirror, flip))
            if not want: continue
            x, y = left + int(u * w), top + int(v * h)
            if not close(px(x, y), want): return f"{px(x, y)} and not {want} at {x},{y}"
            seen.add(want)
    return None if len(seen) == 5 else f"only {len(seen)} colours to compare"


def views(rotation, mirror, flip):
    query = f"rotation={rotation}&mirror={str(mirror).lower()}&flip={str(flip).lower()}"
    cmd("open webrtc://views?" + query)
    deadline = time.time() + 20
    first = None
    while True:
        time.sleep(0.5)
        nodes = cmd("nodes")
        encoder = "no encoder Surface" not in nodes
        frames = int((re.findall(r"texture frames=(\d+)", nodes) or [0])[-1])
        first = frames if first is None else first
        cmd(f"shot {args.shots[0]}/webrtc-views.png")
        w, h, px = png(os.path.join(args.shots[1], "webrtc-views.png"))
        half, side = w // 2, min(w // 4, h // 5)
        bad = {}
        # Where ViewsActivity.place puts them. SurfaceViewRenderer has no vertical mirroring; the app's own turn is no mirroring.
        for name, box, how in (
                ("an EglRenderer without a layout ratio", (0, 0, half, h // 2), (mirror, flip, False)),
                ("SurfaceViewRenderer", (half, 0, half, h // 2), (mirror, False, True)),
                ("an app's EglRenderer on a Surface with a layout ratio", (0, h // 2, half, h * 2 // 5), (mirror, flip, True)),
                ("a FrameListener's bitmap", (half, h // 2, w // 4, h // 5), (mirror, flip, False)),
                ("a movie of an encoder's Surface", (half + w // 4, h // 2, w // 4, h // 5), (mirror, flip, False)),
                ("a TextureView the app turns itself", (half, h * 7 // 10, side, side), (False, False, False)),
                ("an ImageReader's image", (half + w // 4, h * 7 // 10, w // 4, h // 5), (mirror, flip, False))):
            if "encoder" in name and not encoder: continue
            found = wrong(px, box, rotation, *how)
            if found: bad[name] = found
        order = (re.findall(r"last word=(ok|[^\"]*)", nodes) or ["nothing yet"])[0]
        if order != "ok": bad["a frame being drawn when its Surface is cleared or released"] = order
        crowded = re.search(r"crowded encoder=(\d+) of 40", nodes)
        if encoder and not (crowded and 0 < int(crowded.group(1)) < 40): bad["an encoder nobody empties"] = crowded and crowded.group(0)
        if frames <= first: bad["a SurfaceTexture the app reads"] = f"no new frame with its time after {frames}"
        if not bad: break
        if time.time() > deadline:
            fail(f"webrtc://views?{query}: " + "; ".join(f"{k}: {v}" for k, v in bad.items()) + f"; {cmd('video')}")
    print(f"webrtc://views?{query}: the picture is right in all {'seven' if encoder else 'six'} views"
          + ("" if encoder else " (the seventh is an encoder's Surface: --gles on)"))


def turned_stream():
    """The stream sent with a rotation of 90, mirrored: columns swap, then the top edge's square is at the left."""
    cmd("open webrtc://loopback?rotation=90&mirror=true")
    deadline = time.time() + 40
    while True:
        time.sleep(0.5)
        cmd(f"shot {args.shots[0]}/webrtc-turned.png")
        w, h, px = png(os.path.join(args.shots[1], "webrtc-turned.png"))
        got = [px(int(w * x), int(h * y)) for x, y in ((.25, .3), (.75, .3), (.25, .7), (.75, .7))]
        right = all(map(close, got, ((255, 0, 0), (0, 0, 255), (0, 255, 0), (255, 255, 0))))
        square = [y for y in range(h * 9 // 10) if min(px(int(w * .01), y)) > 200]
        if right and square and status()[1] >= 5: break
        if time.time() > deadline:
            fail(f"a stream with a rotation of 90 in a mirrored SurfaceViewRenderer: quarters {got}, "
                 f"square at the left {bool(square)}; {status()[0]}; {cmd('video')}")
    print("the stream with a rotation of 90 is upright and mirrored in a SurfaceViewRenderer")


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
if not args.url:
    for case in ((0, False, False), (90, False, False), (180, True, False), (270, False, True), (90, True, True)):
        views(*case)
    turned_stream()
