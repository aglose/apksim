"""Layouts: an app's own Layout, PreferenceKey, ViewModifier, Shape and styles; Canvas, gestures, animations, AsyncImage, UIKit views."""
import pathlib
import re
import struct
import sys
import zlib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from server import Server  # noqa: E402


def picture():
    """A red PNG of 8 by 8 pixels."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 8, 8, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress((b"\0" + b"\xff\0\0" * 8) * 8)) + chunk(b"IEND", b""))


def answer(path, query):
    if path == "/title":
        return 200, {"title": "Six pictures"}
    return (404, {}) if path == "/picture/5.png" else (200, picture())


def middle(node):
    a, b, c, d = node.rect
    return (a + c) // 2, (b + d) // 2


def check(app):
    server = Server(answer)
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def leave():
        app.cmd("back")
        app.settle()
        app.wait_text("Layouts")

    app.tap_text("Flow")
    app.wait_text("6 widths, the widest is Blackcurrant")
    app.wait_text("The short one fits")
    app.expect(app.find("Plum").rect[1] > app.find("Apple").rect[3], "the words are all on one line")
    app.shot("flow")
    app.tap_text("Remove One")
    app.wait_text("5 widths, the widest is Blackcurrant")
    leave()

    app.tap_text("Geometry")
    app.wait_text("Half is 150")
    app.tap_text("Wide")
    left, right = app.wait_text("Left"), app.wait_text("Right")
    app.expect(left.rect[1] == right.rect[1] and left.rect[2] <= right.rect[0], "Left and Right are not next to each other")
    leave()

    app.tap_text("Drawing")
    x1, y1, x2, _ = app.wait_text("Four dots").rect
    app.expect(app.pixel(x1 + 30 * scale, y1 + 30 * scale)[2] > 200, "no dot in the canvas")
    r, g, b = app.pixel(x1 + 3 * scale, y1 + 3 * scale)
    app.expect(r > 200 and g > 180 and b < 80, "the canvas is not yellow")
    x1, y1, x2, y2 = app.wait_text("Gradient").rect
    first, last = app.pixel(x1 + 15 * scale, (y1 + y2) / 2), app.pixel(x2 - 15 * scale, (y1 + y2) / 2)
    app.expect(first[0] > last[0] + 80 and last[2] > first[2] + 80, f"the gradient goes from {first} to {last}")
    app.shot("drawing")
    leave()

    app.tap_text("Gestures")
    x, y = middle(app.wait_text("Drag me"))
    app.cmd(f"drag {x} {y} {int(x + 100 * scale)} {y} 400")
    app.wait_text("Dragged right")
    app.tap_text("Tapped 0")
    app.wait_text("Tapped 1")
    x, y = middle(app.wait_text("Hold me"))
    app.cmd(f"drag {x} {y} {x} {y} 900")
    app.wait_text("Held")
    leave()

    app.tap_text("Animation")
    app.wait_text("25%")
    app.tap_text("Fill")
    app.wait_text("100%")
    app.wait_text("Finished 1")
    app.tap_text("Hide or Show")
    app.no_text("Now you see me")
    leave()

    app.cmd("open " + server.link("layoutsfixture"))
    app.settle()
    app.tap_text("Pictures")
    app.wait_text("Six pictures")
    app.wait_text("Picture 0")
    app.wait_text("No 5")
    x, y = middle(app.find("Picture 0"))
    app.expect(app.pixel(x, y)[0] > 200 and app.pixel(x, y)[1] < 60, "the picture is not red")
    app.shot("pictures")
    leave()

    app.tap_text("UIKit")
    app.wait_text("It says: typed")
    app.wait_text("Inside UIKit")
    app.tap_text("Native Switch")
    app.wait_text("On")
    app.tap_text("Native Field")
    app.type(" more")
    app.wait_text("It says: typed more")
