"""Lottie: frames as the JSON describes them, a value callback, playing, its example's screens; pop: springs, decays, its
own properties."""
import json
import math
import re
import zipfile


def eased(keys, frame):
    """The value of a property at a frame: between two keys, its cubic Bezier curve of time and progress."""
    for a, b in zip(keys, keys[1:]):
        if frame <= b["t"]:
            one = lambda v: v[0] if isinstance(v, list) else v
            (x1, y1), (x2, y2) = ((one(a[k]["x"]), one(a[k]["y"])) for k in "oi")
            at = lambda t, p, q: 3 * (1 - t) ** 2 * t * p + 3 * (1 - t) * t * t * q + t ** 3
            low, high, x = 0, 1, (frame - a["t"]) / (b["t"] - a["t"])
            for _ in range(40):
                middle = (low + high) / 2
                low, high = (middle, high) if at(middle, x1, x2) < x else (low, middle)
            return [s + (e - s) * at(low, y1, y2) for s, e in zip(a["s"], a["e"])]


def check(app):
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    with zipfile.ZipFile(app.ipa) as z:
        shape = json.loads(z.read("Payload/UseMotion.app/setValueTest.json"))
    square = next(g for g in shape["layers"][0]["shapes"] if g["nm"] == "Rectangle 1")["it"]
    side, place = square[0]["s"]["k"][0], square[-1]

    app.wait_text("Frames")
    app.tap_text("Frames")
    app.wait_text("frame 0")
    left, top = app.wait_text("shape").rect[:2]

    def square_at(frame, colour):
        """The corners of the square are where the JSON puts them: its colour just inside of them, black just outside."""
        x, y = (150 + v for v in eased(place["p"]["k"], frame))
        turn = math.radians(eased(place["r"]["k"], frame)[0])
        w, h, ch, rows = app.pixels()
        for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            for reach, want in ((side / 2 - 3, colour), (side / 2 + 4, (0, 0, 0))):
                dx, dy = sx * reach, sy * reach
                px = round(left + scale * (x + dx * math.cos(turn) - dy * math.sin(turn)))
                py = round(top + scale * (y + dx * math.sin(turn) + dy * math.cos(turn)))
                got = tuple(rows[py][px * ch:px * ch + 3])
                app.expect(all(abs(g - c) < 4 for g, c in zip(got, want)),
                           f"frame {frame}, corner {sx} {sy}: {got}, not {want}")

    square_at(0, (110, 0, 230))
    for frame in (12, 24, 36):
        app.tap_text("Step")
        app.wait_text(f"frame {frame}")
        app.settle()
        square_at(frame, (110, 0, 230))
    app.shot("frame")
    app.tap_text("Green")
    app.wait_text("Shape Layer 1.Ellipse 1.Fill 1.Color")
    app.settle()
    square_at(36, (0, 255, 0))
    app.tap_text("Play")
    app.wait_text("played 1, too short 0", 20)
    app.tap_text("Logo")
    app.settle()
    # Its JSON fills the background with 0, 0.82, 0.76.
    app.expect(app.pixel(70 * scale, top + 370 * scale) == (0, 209, 194), "the logo's background")
    colours = app.region(60 * scale, top + 420 * scale, 330 * scale, top + 580 * scale)
    app.expect(colours.get((255, 255, 255), 0) > 500 and colours.get((0, 122, 135), 0) > 500, "the letters of the logo")
    app.shot("logo")
    app.cmd("back")

    app.tap_text("Pop")
    app.wait_text("Spring")
    app.tap_text("Spring")
    app.wait_text("sprang to 300, over it 1, start reach stop block", 20)
    app.tap_text("Colour")
    app.wait_text("coloured")
    app.tap_text("Count")
    app.wait_text("counted")
    app.wait_text("500 points")
    app.settle()
    l, t, r, b = app.wait_text("box").rect
    app.expect(app.pixel((l + r) / 2, (t + b) / 2) == (0, 0, 255) and app.pixel(l + 4, t + 4) == (255, 255, 255),
               "blue and round")
    app.tap_text("Shrink")
    app.wait_text("shrunk to 0.50", 20)
    small = app.wait_text("box").rect
    app.expect(abs(small[2] - small[0] - 40 * scale) < 3, f"half as wide: {small}")
    app.tap_text("Home")
    app.settle()
    l, t, r, b = app.wait_text("box").rect
    app.cmd(f"swipe {(l + r) // 2} {(t + b) // 2} {(l + r) // 2 + 80 * scale} {(t + b) // 2} 150")
    app.wait_text("rolled on 1", 20)
    app.shot("pop")
