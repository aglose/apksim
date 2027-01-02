"""Keys, numbers and Markdown in a Text, and the environment's values that a text, a symbol and a button look at."""
GAPS = {
    f"SwiftUI the environment's {k}: nothing here looks at it"
    for k in ("symbolColorRenderingMode",)}


def check(app):
    keys(app)
    lines(app)
    colors(app)
    app.expect(not any("environment's" in g for g in app.gaps()), f"what is looked at is no gap: {app.gaps()}")
    app.tap_text("Unread")
    app.wait_text("last")
    app.expect(app.gaps() == GAPS, f"each key that nothing looks at says so: {GAPS ^ app.gaps()}")


def keys(app):
    for t in ["From the table", "greeting.key", "1,234,567 views", "Year 2,024", "1,234.5 l ff",
              "Aus der Tabelle", "1.234,5 kg", "14. November 2023",
              "Bold and a*b*c here at 100%", "2 * 3 = 6, red and blue", "one file in a*b*c", "1,200 files in a*b*c",
              "on November 14, 2023", "of 2023 and 5", "November 14, 2023", "res 3,000"]:
        app.wait_text(t)


def lines(app):
    app.tap_text("Lines")
    app.wait_text("UPPER 1")
    app.wait_text("lower 1")
    app.settle()
    size = lambda t: (lambda r: (r[2] - r[0], r[3] - r[1]))(next(n for n in app.nodes() if n.text.startswith(t)).rect)
    one = size("one ")[1]
    app.expect(size("two ")[1] > 1.7 * one and size("two ")[1] < 2.3 * one, f"one line {one}, two {size('two ')}")
    app.expect(size("free ")[1] > 3.5 * one, f"no limit: {size('free ')}")
    rows = round(size("wide ")[1] / one / 2)
    app.expect(size("wide ")[1] > size("free ")[1] + 40 * 2, f"space between lines: {size('wide ')} and {size('free ')}, {rows}")
    app.expect(size("small ")[1] <= one + 2 and size("small ")[0] <= 262, f"a smaller letter: {size('small ')}")
    w, h, ch, px = app.pixels()

    def ink(start, line, of):
        """The middle of what is drawn in a line of a text, as a part of its width."""
        a, b, c, d = next(n for n in app.nodes() if n.text.startswith(start)).rect
        y1, y2 = int(b + (d - b) * line / of), int(b + (d - b) * (line + 1) / of)
        xs = [x for y in range(y1, y2) for x in range(int(a), int(c)) if px[y][x * ch] < 128]
        return (sum(xs) / len(xs) - a) / (c - a)
    app.expect(ink("trailing", 1, 2) > 0.85, f"the last line at the end: {ink('trailing', 1, 2)}")
    app.expect(0.4 < ink("centered", 1, 2) < 0.6, f"the last line in the middle: {ink('centered', 1, 2)}")
    a, b, c = (app.find(t).rect for t in "<|>")
    app.expect(c[0] - b[2] > b[0] - a[2] > 10, f"a larger symbol: {a}, {b}, {c}")
    app.shot("lines")


def colors(app):
    app.tap_text("Colors")
    app.wait_text("light compact regular large true")
    app.wait_text("dark regular regular large true")
    app.settle()

    def color(t):
        """The colour furthest from the background in a text."""
        return max(app.region(*app.find(t).rect), key=lambda c: sum(abs(a - b) for a, b in zip(c, (255, 255, 255))))
    for t in ["tinted", "tinted by its key", "tinted by a style", "accented"]:
        app.expect(color(t)[0] > 200 and color(t)[2] < 120, f"{t} is red: {color(t)}")
    app.expect(color("plain blue")[2] > 200 and color("plain blue")[0] < 80, f"blue: {color('plain blue')}")
    app.expect(sum(color("label")) < 90, f"a label on white: {color('label')}")
    app.expect(sum(color("label in dark")) > 700, f"a label for a dark screen: {color('label in dark')}")
    app.cmd("appearance dark")
    app.wait_text("dark compact regular large true")
    app.cmd("appearance light")
    app.wait_text("light compact regular large true")
    app.shot("colors")
