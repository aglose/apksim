"""What shapes, styles, effects, Canvas, images and texts look like: the colors at places of each."""
import re
import time

R, B, W, G, K = (255, 59, 48), (0, 122, 255), (255, 255, 255), (52, 199, 89), (0, 0, 0)
GAPS = set()


def check(app):
    s = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def look(rows):
        app.settle()
        w, h, ch, px = app.pixels()
        for name, places in rows.items():
            a, b, c, d = app.find(name).rect
            for (x, y), want in places.items():
                at = int((b + d) / 2 + (y - 20) * s), int(a + (110 + x) * s)
                got = tuple(px[at[0]][at[1] * ch:at[1] * ch + 3])
                near = want(got) if callable(want) else all(abs(p - q) <= 12 for p, q in zip(got, want))
                app.expect(near, f"{name} at {x}, {y}: {got}" + ("" if callable(want) else f", not {want}"))

    def page(name, rows):
        app.tap_text(name)
        app.wait_text(next(iter(rows)))
        app.shot(name.lower())
        look(rows)

    mid = (40, 20)
    page("Shapes", {
        "rectangle": {(2, 2): R, (78, 38): R},
        "circle": {mid: R, (22, 20): R, (18, 20): W, (23, 3): W},
        "ellipse": {mid: R, (4, 20): R, (4, 4): W},
        "capsule": {mid: R, (20, 2): R, (2, 2): W},
        "rounded": {(16, 2): R, (1, 1): W, (2, 20): R},
        "stroke": {(-3, 20): R, (3, 20): R, (6, 20): W, mid: W},
        "border": {(-2, 20): W, (6, 20): R, (10, 20): W},
        "dashed": {(10, 20): R, (30, 20): W, (50, 20): R, (10, 12): W},
        "trim": {(10, 20): W, (30, 20): R, (50, 20): W},
        "inset": {(8, 20): W, (12, 20): R, (40, 8): W},
        "wedge": {(40, 10): R, (40, 30): W},
        "even-odd": {(10, 20): R, mid: W},
        "moved": {(70, 10): R, (50, 10): W, (70, 30): W},
        # A square at the left of the frame, a quarter turn round the middle of it.
        "turned": {(40, -15): R, (40, 15): R, (10, 20): W},
    })
    a, b, c, d = app.find("wedge").rect
    app.tap(a + 150 * s, (b + d) / 2 + 15 * s)
    look({"wedge": {(40, 30): R}})
    red, blue = (lambda c: c[0] > 200 and c[2] < 110), (lambda c: c[2] > 200 and c[0] < 80)
    purple = lambda c: 90 < c[0] < 170 and 100 < c[2] < 200
    page("Paint", {
        "linear": {(2, 20): red, (78, 20): blue, mid: purple},
        "linear shape": {(40, 2): red, (40, 38): blue, (1, 1): W},
        "radial": {mid: red, (79, 20): blue, (60, 20): purple},
        "angular": {(78, 21): red, (2, 20): blue},
        "elliptical": {mid: red, (79, 20): blue, (40, 1): blue},
        "stops": {(38, 20): R, (42, 20): B},
        "material": {(10, 3): K, (10, 20): lambda c: 120 < c[0] < 240, (70, 20): lambda c: c[0] > 215, (44, 20): lambda c: 190 < c[0] < 240},
        "background": {(22, 20): R, (10, 20): B, (1, 1): W},
        "overlay": {(10, 10): R, (30, 10): B},
        "frame line": {(3, 20): R, mid: B},
        "levels": {(10, 20): R, mid: B, (70, 20): G},
        "two over": {mid: B, (-3, 20): R, (3, 20): R},
        "mesh": {(3, 20): red, (30, 20): red, (77, 20): blue, (60, 20): purple},
        "wide mask": {(10, 20): W, (24, 20): lambda c: c[0] > 150, (56, 20): lambda c: c[2] > 150},
    })
    light = lambda c: c[0] > 230 and 110 < c[1] < 200
    page("Effects", {
        "opacity": {mid: light},
        "view opacity": {(20, 20): light, (60, 20): lambda c: 100 < c[0] < 150},
        "hidden": {(20, 20): W, (60, 20): W},
        "scale": {(10, 20): W, (30, 20): R, (50, 20): B, (30, 5): W},
        "scale corner": {(10, 10): R, (30, 10): B, (30, 30): W},
        "rotate": {(20, 20): B, (60, 20): R},
        "clip": {(10, 20): W, (30, 20): R, (50, 20): B},
        "clip path": {(10, 5): R, (70, 5): B, (5, 35): W, (38, 35): R},
        "corners": {(2, 2): W, (20, 20): R, (2, 20): R},
        "shadow": {(70, 20): R, (40, 20): W},
        "blur": {mid: lambda c: c[0] > 240 and 100 < c[1] < 210, (-3, 20): lambda c: c[1] < 250, (12, 20): lambda c: c[1] < 100},
        "gray": {(20, 20): lambda c: max(c) - min(c) < 8 and c[0] < 200, (60, 20): lambda c: max(c) - min(c) < 8},
        "inverted": {(20, 20): (0, 196, 207), (60, 20): (255, 133, 0)},
        "multiply": {mid: lambda c: c[0] < 20 and c[1] > 180 and c[2] < 20},
        "turned over": {(20, 20): B, (60, 20): R},
    })
    page("Canvas", {
        "fill": {(20, 20): R, (60, 20): W},
        "copies": {(10, 20): B, (30, 20): W, (50, 20): light, (70, 20): W},
        "gradient": {(2, 20): red, (78, 20): blue},
        "clip to": {(10, 20): W, mid: R, (22, 2): W},
        "symbols": {(20, 20): R, mid: W, (60, 20): R},
        "words": {(-20, 20): lambda c: True},
        "filter": {mid: lambda c: 100 < c[1] < 210, (20, 20): red},
        "threshold": {(10, 20): W, (30, 20): W, (50, 20): G, (70, 20): W},
        "alpha tint": {(20, 10): (255, 157, 152), (60, 10): (255, 206, 203), (20, 30): W},
        "layer": {(20, 20): light, (60, 20): W},
        "upside": {(20, 10): R, (60, 10): B, (20, 30): B},
        "drawn image": {(20, 20): W, (60, 20): R},
        "rendered": {(20, 20): R, (60, 20): B},
    })
    a, b, c, d = app.find("words").rect
    app.expect(any(red(k) for k in app.region(a + 110 * s, b - 5 * s, a + 190 * s, d + 5 * s)), "a Text in a Canvas")
    page("Images", {
        "own size": {(35, 15): R, (45, 15): B, (20, 20): W},
        "stretched": {(20, 10): R, (60, 10): B, (20, 30): B},
        "tiled": {(5, 5): R, (15, 5): B, (25, 5): R, (45, 25): R},
        "template": {(20, 10): G, (60, 30): G},
        "symbol": {mid: R},
        "large symbol": {mid: R, (15, 20): R},
        "variant": {mid: R},
        "painted": {(15, 20): red, (68, 20): blue},
        "paint of it": {(5, 5): R, (15, 5): B, (25, 5): R},
        "from a file": {(20, 10): R, (60, 10): B},
        "from nowhere": {mid: R},
    })
    # Each 33 pt image takes about 29.5 pt of layout. The right and left
    # alignment insets face each other, so the two image frames overlap.
    left, right = (app.wait_text(name).rect for name in ("rotate left", "rotate right"))
    for rect in (left, right):
        app.expect(abs((rect[2] - rect[0]) / s - 33) < 1, f"full symbol width: {rect}")
    app.expect(abs((left[2] - right[0]) / s - 7) < 1, f"symbol overhang: {left}, {right}")
    texts(app, s)
    more(app, s)
    calm(app, look, red)
    app.expect(app.gaps() == GAPS, f"gaps: {GAPS ^ app.gaps()}")


def texts(app, s):
    app.tap_text("Text")
    app.wait_text("bold after font")
    app.settle()
    app.shot("text")
    at = lambda t: next(n for n in app.nodes() if n.text.startswith(t)).rect
    ink = lambda t: (lambda c: sum(n for k, n in c.items() if sum(k) < 300) / sum(c.values()))(app.region(*at(t)))
    app.expect(ink("bold after font") > 1.2 * ink("light in bold"), f"bold: {ink('bold after font')} and {ink('light in bold')}")
    app.expect(ink("bold by its view") > 1.2 * ink("light in bold"), f"bold by its view: {ink('bold by its view')}")
    a, b, c, d = at("MMMMMM")
    first, last = app.region(a, b, a + 25 * s, d), app.region(c - 25 * s, b, c, d)
    app.expect(any(k[0] > 200 and k[2] < 110 for k in first) and not any(k[2] > 200 and k[0] < 80 for k in first), "letters begin red")
    app.expect(any(k[2] > 200 and k[0] < 80 for k in last) and not any(k[0] > 200 and k[2] < 110 for k in last), "letters end blue")
    a, b, c, d = at("Go to")
    app.tap(a + 8 * s, (b + d) / 2)
    app.settle()
    app.wait_text("said nothing")
    app.tap(a + (c - a) * 0.5, (b + d) / 2)
    app.wait_text("said https://example.com/a")
    a, b, c, d = at("underlined")
    app.expect(any(k[0] > 200 and k[1] < 120 for k in app.region(a, d - 8 * s, a + 40 * s, d)), "a red line under a text")
    for t, covered in (("a covered", True), ("secret", True), ("not secret", False)):
        dark = any(sum(k) < 200 for k in app.region(*at(t)))
        app.expect(dark != covered, f"{t} is " + ("shown" if covered else "covered"))
    one = at("not secret")
    three = at("reserved")
    app.expect(2.7 < (three[3] - three[1]) / (one[3] - one[1]) < 3.3, f"room for three lines: {three}, {one}")
    first = next(n.text for n in app.nodes() if n.text.startswith("1:0"))
    app.no_text(first)
    app.wait_text("2 hours, 13 minutes")
    app.expect(at("large")[3] - at("large")[1] > 2 * (one[3] - one[1]), f"a larger type size: {at('large')}")


def more(app, s):
    app.tap_text("More")
    app.wait_text("scheme light ten 10.0")
    app.wait_text("resolved #FF8000FF")
    app.shot("more")
    a, b, c, d = app.find("hit").rect
    y = (b + d) / 2
    app.tap(a + 150 * s, y)
    app.wait_text("said hit")
    a, b, c, d = app.find("hit all").rect
    app.tap(a + 115 * s, (b + d) / 2 - 15 * s)
    app.wait_text("said hit all")
    app.tap_text("Dark")
    app.wait_text("scheme dark ten 10.0")
    app.tap_text("Dark")
    app.wait_text("scheme light ten 10.0")
    app.wait_text("five kilometers")
    app.tap_text("Count")
    app.wait_text("count 2")
    a, b, c, d = app.wait_text("copied text").rect
    app.cmd(f"drag {(a + c) // 2} {(b + d) // 2} {(a + c) // 2} {(b + d) // 2} 900")
    app.tap_text("Copy")
    app.expect(app.cmd("clipboard") == "copied text", app.cmd("clipboard"))


def calm(app, look, red):
    """With another value in the environment that nothing painted looks at, one text is drawn and nothing else."""
    app.tap_text("Calm")
    app.wait_text("beat 0")
    app.settle()
    app.shot("calm")

    def counted(step):
        was = app.counts()
        step()
        app.settle()
        return {k: n - was[k] for k, n in app.counts().items()}

    def beat(first):
        for n in range(first, first + 3):
            app.tap_text("Beat")
            app.wait_text(f"beat {n}")

    beat(1)
    n = counted(lambda: beat(4))
    most = {"displays": 6, "texts": 20, "measured": 60, "placed": 40, "preferences": 30, "symbols": 0, "pictures": 0, "catalogs": 0, "blurs": 0}
    app.expect(all(n[k] <= m for k, m in most.items()), f"three beats: {n}, not at most {most}")
    look({"radial": {(40, 20): red}})
    app.tap_text("Other colors")
    look({"radial": {(40, 20): lambda c: c[1] > 150 and c[0] < 100}})
    rest = counted(lambda: time.sleep(1))
    app.expect(not any(rest.values()), f"a screen at rest: {rest}")
    app.pixels()
    n = counted(lambda: (app.pixels(), app.pixels()))
    app.expect(n["frames"] == 0, f"two pictures of a screen that shows what it did: painted {n['frames']} times")
