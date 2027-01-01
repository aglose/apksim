#!/usr/bin/env python3
"""Checks native/ios/common/ios_encoder_linux.c by decoding what it encodes, and ios_protocol.c over it.

Usage: ios-encoder-linux-check.py [--cc CC]
Needs a C compiler, zlib's headers and one JPEG decoder (Pillow, djpeg or ffmpeg): without them it fails, not skips.
"""
import argparse, io, math, os, random, shutil, socket, struct, subprocess, sys, tempfile, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMMON = os.path.join(ROOT, "native/ios/common")
checks = 0


def check(ok, what):
    global checks
    checks += 1
    if not ok:
        sys.exit(f"FAIL: {what}")


def decode_png(data):
    """(width, height, channels, samples) of the 8-bit RGB and RGBA PNGs this encoder writes, checking every CRC."""
    check(data[:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
    at, idat, types = 8, b"", []
    while at < len(data):
        n, kind = struct.unpack(">I4s", data[at:at + 8])
        body = data[at + 8:at + 8 + n]
        check(struct.unpack(">I", data[at + 8 + n:at + 12 + n])[0] == zlib.crc32(kind + body), f"CRC of {kind}")
        types.append(kind)
        if kind == b"IHDR":
            w, h, depth, color, comp, filt, lace = struct.unpack(">IIBBBBB", body)
            check((depth, comp, filt, lace) == (8, 0, 0, 0) and color in (2, 6), "IHDR")
        elif kind == b"IDAT":
            idat += body
        at += 12 + n
    check(at == len(data) and types == [b"IHDR", b"IDAT", b"IEND"], f"PNG chunks {types}")
    bpp = 3 if color == 2 else 4
    raw, n = zlib.decompress(idat), w * bpp
    check(len(raw) == h * (n + 1), "PNG data length")
    out, above = bytearray(), bytearray(n)
    for y in range(h):
        f, row = raw[y * (n + 1)], bytearray(raw[y * (n + 1) + 1:(y + 1) * (n + 1)])
        check(f in (1, 2), f"PNG filter {f}")
        for i in range(n):
            row[i] = (row[i] + (above[i] if f == 2 else row[i - bpp] if i >= bpp else 0)) & 255
        out += row
        above = row
    return w, h, bpp, bytes(out)


def jpeg_decoder():
    try:
        from PIL import Image

        def pillow(data):
            im = Image.open(io.BytesIO(data))
            im.load()
            return im.size[0], im.size[1], im.convert("RGB").tobytes()
        return "Pillow", pillow
    except ImportError:
        pass

    def ppm(cmd):
        def run(data):
            r = subprocess.run(cmd, input=data, capture_output=True)
            check(r.returncode == 0 and not r.stderr.strip(), f"{cmd[0]}: {r.stderr.decode(errors='replace')[-300:]}")
            magic, size, top, body = r.stdout.split(b"\n", 3)
            check(magic == b"P6" and top == b"255", f"{cmd[0]} output")
            return (*map(int, size.split()), body)
        return run
    if shutil.which("djpeg"):
        return "djpeg", ppm(["djpeg", "-ppm"])
    if shutil.which("ffmpeg"):
        return "ffmpeg", ppm(["ffmpeg", "-v", "error", "-f", "mjpeg", "-i", "-", "-f", "image2pipe", "-c:v", "ppm", "-"])
    sys.exit("FAIL: no JPEG decoder: install python3-pil, libjpeg-turbo-progs or ffmpeg")


def image(kind, w, h, seed=1):
    """w x h RGB samples."""
    rnd = random.Random(seed)
    if kind == "noise":
        return rnd.randbytes(w * h * 3)
    if kind == "checker":
        return b"".join(bytes(3) if (x + y) & 1 else b"\xff\xff\xff" for y in range(h) for x in range(w))
    if kind == "smooth":
        return b"".join(bytes((40 + 150 * x // w, 60 + 120 * y // h, 200 - 90 * (x + y) // (w + h)))
                        for y in range(h) for x in range(w))
    return bytes(kind) * (w * h)  # one color


def pack(rgb, w, h, order, stride, alpha=255):
    """rgb as rows of `stride` bytes in BGRA or RGBA, the padding filled with junk no encoder may read as pixels."""
    out = bytearray()
    for y in range(h):
        row = bytearray()
        for x in range(w):
            r, g, b = rgb[(y * w + x) * 3:(y * w + x) * 3 + 3]
            row += bytes((b, g, r, alpha)) if order == "bgra" else bytes((r, g, b, alpha))
        out += row + b"\xa5" * (stride - w * 4)
    return bytes(out)


def psnr(a, b):
    se = sum((x - y) ** 2 for x, y in zip(a, b))
    return 99.0 if se == 0 else 10 * math.log10(255 * 255 * len(a) / se)


def recv_exact(s, n):
    out = b""
    while len(out) < n:
        part = s.recv(n - len(out))
        check(part, "the stream closed")
        out += part
    return out


def recv_line(s):
    out = b""
    while not out.endswith(b"\n"):
        out += recv_exact(s, 1)
    return out[:-1].decode()


def recv_frame(s):
    n = struct.unpack(">i", recv_exact(s, 4))[0]
    body = recv_exact(s, n)
    w, h, micros, encode = struct.unpack(">iiqi", body[:20])
    check(micros > 1_600_000_000_000_000 and 0 <= encode < 10_000_000, "frame times")
    return w, h, body[20:]


def check_stream(exe, decode, tmp):
    w, h = 150, 300
    rgb = image("smooth", w, h)
    p = subprocess.Popen([exe, "serve", str(w), str(h)], stdin=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        p.stdin.write(pack(rgb, w, h, "bgra", w * 4))
        p.stdin.close()
        line = p.stderr.readline().decode()
        check(line.startswith("[apksim] control port "), f"port line {line!r}")
        port = int(line.split()[-1])

        def connect():
            s = socket.create_connection(("127.0.0.1", port), timeout=20)
            return s

        s = connect()
        s.sendall(b"stream 80 h264,jpeg 4000 still\n")
        reply = recv_line(s)
        check(reply == "ok stream jpeg", f"without a video encoder: {reply!r}")
        fw, fh, data = recv_frame(s)
        dw, dh, got = decode(data)
        check((fw, fh, dw, dh) == (w, h, w, h) and psnr(rgb, got) > 34, f"first frame {fw}x{fh}, {dw}x{dh}")
        s.sendall(b"viewport 75 150\n")
        while True:
            fw, fh, data = recv_frame(s)
            if fw >> 16:
                break
        ew, eh = 74, 150  # 150 / 2 made even
        check((fw, fh) == (ew | w << 16, eh | h << 16) and decode(data)[:2] == (ew, eh), f"half-size frame {fw:#x} {fh:#x}")
        s.close()

        c = connect()
        shot = os.path.join(tmp, "shot.png")
        c.sendall(f"shot {shot}\nshot {tmp}/missing/x.png\nquit\n".encode())
        check(recv_line(c) == "ok", "shot")
        check(recv_line(c) == "error: shot failed", "shot into a folder that is not there")
        check(recv_line(c) == "ok", "quit")
        with open(shot, "rb") as f:
            check(decode_png(f.read()) == (w, h, 3, rgb), "shot pixels")
        check([n for n in os.listdir(tmp) if ".tmp." in n] == [], "temp files left")
        check(p.wait(20) == 0, f"exit {p.returncode}")
    finally:
        if p.poll() is None:
            p.kill()
        err = p.stderr.read().decode(errors="replace")
        if err:
            print(err, file=sys.stderr)
        p.wait()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", default=shutil.which("gcc") or shutil.which("clang") or "cc")
    a = ap.parse_args()
    decoder, decode = jpeg_decoder()
    with tempfile.TemporaryDirectory(prefix="ios-encoder-") as tmp:
        exe = os.path.join(tmp, "ios_encoder_linux_test")
        cmd = [a.cc, "-O1", "-g", "-Wall", "-Wextra", "-Werror", "-pthread", "-I", COMMON,
               *(os.path.join(COMMON, f) for f in ("ios_encoder_linux.c", "ios_protocol.c", "ios_encoder_linux_test.c")),
               "-lz", "-lm", "-o", exe]
        san = ["-fsanitize=address,undefined", "-fno-sanitize-recover=all"]
        sanitized = subprocess.run(cmd + san, capture_output=True).returncode == 0
        if not sanitized:  # a compiler without the sanitizer runtimes
            subprocess.run(cmd, check=True)

        def enc(kind, *args, pixels):
            r = subprocess.run([exe, kind, *map(str, args)], input=pixels, capture_output=True)
            check(r.returncode == 0, f"{kind} {args}: exit {r.returncode} {r.stderr.decode(errors='replace')[-2000:]}")
            return r.stdout

        sizes = [(1, 1), (1, 9), (2, 2), (7, 3), (16, 16), (17, 33), (120, 70)]
        for i, (w, h) in enumerate(sizes):
            order, stride = ("bgra", "rgba")[i & 1], w * 4 + (0, 12)[i % 3 == 0]
            for kind in ("noise", "smooth", "checker", (255, 0, 0)):
                rgb = image(kind, w, h)
                pixels = pack(rgb, w, h, order, stride)
                what = f"{kind} {w}x{h} {order} stride {stride}"
                check(decode_png(enc("png", w, h, stride, order, "opaque", -1, pixels=pixels)) == (w, h, 3, rgb), f"PNG {what}")
                for q in (10, 80, 100):
                    dw, dh, got = decode(enc("jpeg", w, h, stride, order, q, pixels=pixels))
                    check((dw, dh, len(got)) == (w, h, w * h * 3), f"JPEG q{q} {what}: {dw}x{dh}")
                    if kind in ("smooth", (255, 0, 0)) and w >= 16:
                        floor = {10: 24, 80: 32, 100: 36}[q]
                        check(psnr(rgb, got) >= floor, f"JPEG q{q} {what}: {psnr(rgb, got):.1f} dB, wants {floor}")
        big = image("noise", 400, 300)  # more than the first output buffer holds
        check(decode_png(enc("png", 400, 300, 1600, "bgra", "opaque", -1, pixels=pack(big, 400, 300, "bgra", 1600)))[3] == big, "PNG growth")
        check(decode(enc("jpeg", 400, 300, 1600, "bgra", 100, pixels=pack(big, 400, 300, "bgra", 1600)))[:2] == (400, 300), "JPEG growth")
        for name, color in (("red", (255, 0, 0)), ("green", (0, 255, 0)), ("blue", (0, 0, 255)), ("white", (255,) * 3), ("black", (0,) * 3)):
            got = decode(enc("jpeg", 24, 24, 96, "bgra", 90, pixels=pack(image(color, 24, 24), 24, 24, "bgra", 96)))[2]
            check(max(abs(x - y) for x, y in zip(got, color * 576)) <= 3, f"JPEG {name} came out {tuple(got[:3])}")
        lens = [len(enc("jpeg", 120, 70, 480, "bgra", q, pixels=pack(image("noise", 120, 70), 120, 70, "bgra", 480))) for q in (10, 50, 80, 100)]
        check(lens == sorted(set(lens)), f"JPEG sizes by quality {lens}")

        # The still frame's flag byte, and premultiplied input written with its own alpha.
        rgb = image("smooth", 20, 10)
        still = enc("png", 20, 10, 80, "bgra", "opaque", 2, pixels=pack(rgb, 20, 10, "bgra", 80))
        check(still[0] == 2 and decode_png(still[1:]) == (20, 10, 3, rgb), "PNG with a flag byte")
        px = bytes((50, 100, 25, 128)) + bytes((1, 2, 3, 255)) + bytes(4) + bytes((10, 0, 10, 10))
        check(decode_png(enc("png", 4, 1, 16, "rgba", "alpha", -1, pixels=px))[2:] ==
              (4, bytes((100, 199, 50, 128)) + bytes((1, 2, 3, 255)) + bytes(4) + bytes((255, 0, 255, 10))), "PNG with alpha")

        for k in (2, 3, 4, 7, 16):
            w, h = k * 6 + k - 1, k * 4 + 1
            src = random.Random(k).randbytes(w * h * 4)
            tw, th = w // k & ~1, h // k & ~1
            want = bytes((sum(src[((y * k + j) * w + x * k + i) * 4 + c] for j in range(k) for i in range(k)) + k * k // 2) // (k * k)
                         for y in range(th) for x in range(tw) for c in range(4))
            check(enc("scale", w, h, tw, th, k, pixels=src) == want, f"downscale by {k}")

        check_stream(exe, decode, tmp)
    print(f"ios-encoder-linux-check: ok, {checks} checks ({decoder}{', address and undefined sanitizers' if sanitized else ''})")


if __name__ == "__main__":
    main()
