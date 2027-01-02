"""Exercise shot-webp on one control connection. Linux needs the system libwebp.so.7."""
import base64
import ctypes
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile


def decode(data):
    if data[:4] != b"RIFF" or data[8:12] != b"WEBP" or int.from_bytes(data[4:8], "little") != len(data) - 8:
        raise AssertionError("shot-webp: invalid RIFF or length")
    if sys.platform == "linux":
        webp = ctypes.CDLL("libwebp.so.7")
        webp.WebPDecodeRGBA.restype = ctypes.c_void_p
        webp.WebPDecodeRGBA.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_int),
                                        ctypes.POINTER(ctypes.c_int)]
        webp.WebPFree.argtypes = [ctypes.c_void_p]
        webp.WebPFree.restype = None
        w, h = ctypes.c_int(), ctypes.c_int()
        pixels = webp.WebPDecodeRGBA(data, len(data), ctypes.byref(w), ctypes.byref(h))
        if not pixels:
            raise AssertionError("shot-webp: libwebp could not decode the picture")
        try:
            rgba = ctypes.string_at(pixels, w.value * h.value * 4)
        finally:
            webp.WebPFree(pixels)
        return w.value, h.value, lambda x, y: struct.unpack_from("4B", rgba, 4 * (y * w.value + x))
    if sys.platform == "darwin":
        from png_pixels import read_png
        with tempfile.TemporaryDirectory() as tmp:
            src, dest = Path(tmp) / "fixture.webp", Path(tmp) / "fixture.png"
            src.write_bytes(data)
            subprocess.run(["/usr/bin/sips", "-s", "format", "png", src, "--out", dest],
                           check=True, stdout=subprocess.DEVNULL, timeout=10)
            return read_png(dest)
    # The Windows ART check has no system WebP decoder. Verify the stored dimensions there too.
    print("shot-webp: checking WebP headers only on", sys.platform, file=sys.stderr)
    if data[12:16] == b"VP8L" and data[20] == 0x2f:
        bits = int.from_bytes(data[21:25], "little")
        return (bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1, None
    if data[12:16] == b"VP8 " and data[23:26] == b"\x9d\x01\x2a":
        return (*struct.unpack_from("<HH", data, 26), None)
    raise AssertionError("shot-webp: unrecognized WebP picture")


def check_shot_webp(f, raw_path=None):
    """f is the instance's already authenticated text stream."""
    def ask(command):
        f.write(command + "\n")
        f.flush()
        reply = f.readline(1 << 20)
        if not reply.endswith("\n"):
            raise AssertionError(f"{command}: missing or oversized reply")
        return reply[:-1]

    def shot(args, width, height, checked=False):
        prefix = "checked " if checked else ""
        fields = ask(prefix + "shot-webp " + args).split(" ")
        expected = (["ok"] if checked else []) + ["ok", "webp", str(width), str(height)]
        if fields[:-1] != expected:
            raise AssertionError(f"shot-webp {args}: expected one {width}x{height} image")
        w, h, pixel = decode(base64.b64decode(fields[-1], validate=True))
        if (w, h) != (width, height):
            raise AssertionError(f"shot-webp {args}: image dimensions {w}x{h} disagree with reply")
        return pixel

    shot("13 19 96 64 48 80", 48, 32)
    for args in ("2147483647 0 8 8 0 80", "0 0 8 8 0 101", "0 0 8 8 0"):
        if not ask("shot-webp " + args).startswith("error: "):
            raise AssertionError(f"shot-webp {args}: expected rejection")
    if not ask("checked shot-webp 0 0 1 1 0 -1").startswith("failed error: "):
        raise AssertionError("checked shot-webp: expected a failed command")
    if raw_path is not None and ask(f"shot --raw {raw_path}") != "ok":
        raise AssertionError("shot --raw failed")
    left, top, width, height = 23, 41, 223, 143
    pixel = shot(f"{left} {top} {width} {height} 256 100", width, height, checked=True)
    if raw_path is not None:
        # Sample the settled app title and its background. Allow for lossy WebP at text edges.
        from png_pixels import read_png
        _, _, raw = read_png(raw_path)
        for y in range(0, height, 8):
            for x in range(0, width, 8):
                expected, actual = raw(left + x, top + y)[:3], pixel(x, y)[:3]
                if max(abs(a - b) for a, b in zip(expected, actual)) > 32:
                    raise AssertionError(f"shot-webp at {x},{y}: {actual}, shot --raw: {expected}")
    if ask("ping") != "pong":
        raise AssertionError("control connection out of sync after shot-webp")


if __name__ == "__main__":
    with socket.create_connection(("127.0.0.1", int(sys.argv[1])), 10) as client, client.makefile("rw", encoding="utf-8") as f:
        with tempfile.TemporaryDirectory() as tmp:
            check_shot_webp(f, Path(tmp) / "raw.png" if sys.platform in ("linux", "darwin") else None)
