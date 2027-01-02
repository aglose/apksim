"""AFNetworking's own tests, against a server of ours in the place of httpbin.org."""
import pathlib
import struct
import sys
import zlib

sys.path.insert(0, str(pathlib.Path(__file__).parents[2] / "xctest"))
import httpbin  # noqa: E402
import suite  # noqa: E402

GAPS = ['web pages (the plugin "web" is not there: PLUGINS.md)']
FAILS = {f"AFURLSessionManagerTests/testSwizzlingIsWorkingAsExpectedForBackground{kind}Task": "looks a private class of iOS up by its name, __NSCFBackground..."
         for kind in ("Data", "Upload", "Download")}


def big_png(side):  # one that takes many reads: its data is not compressed
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes((x * 7 + y) % 256 for x in range(side * 3)) for y in range(side))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 0)) + chunk(b"IEND", b"")


IMAGES = [(pathlib.Path(__file__).parents[3] / "apps" / p).read_bytes() for p in ("CheckGraphics/Resources/flag@3x.png", "CheckGraphics/Resources/turned.jpg")]
SERVER = httpbin.Server({"/images/New-Image-of-the-Galaxy-Messier-94-also-Known-as-NGC-4736.jpg": (big_png(1000), "image/png")}, IMAGES)
ENV = {"HTTPBIN_BASE_URL": SERVER.base}


def check(app):
    suite.check(app, 246, FAILS)
