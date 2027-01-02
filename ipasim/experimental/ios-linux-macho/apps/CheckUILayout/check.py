"""Layout: places that were worked out by hand from the documentation, in points."""
import os
import re

SLOW = float(os.environ.get("APKSIM_TEST_SLOW", 1))
LESS = 5


def check(app):
    def box(text):
        a, b, c, d = [v / scale for v in app.find(text).rect]
        return a, b, c - a, d - b

    def near(got, want, what):
        app.expect(all(abs(g - w) < 0.75 for g, w in zip(got, want)), f"{what}: {got} instead of {want}")

    def page(name, first):
        app.tap_text(name)
        app.wait_text(first)
        app.settle()

    app.wait_text("overlay")
    app.settle()
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    places(app, box, near)
    app.shot("places")
    page("Grids", "line")
    grids(app, box, near)
    page("Reader", "mark")
    reader(app, box, near)
    page("Edges", "bar")
    edges(app, box, near, scale)
    page("Fit", "short")
    fit(app, box, near)
    page("Scale", "row 3")
    # One of a thousand rows costs little beside all of them, however fast the machine is; the time alone is only a stop.
    took = lambda what: [float(m[1]) for m in map(re.compile(rf"changed {what} in ([\d.]+) ms").search, app.log) if m]
    for n in range(12):  # the best of them counts: what else the machine does can slow one down
        app.tap_text(f"change {n}")
        app.wait_text(f"change {n + 1}")
        app.wait_text(f"mark {n + 1}")
        app.tap_text(f"all {n}")
        app.wait_text(f"all {n + 1}", 60)
        one, every = min(took("one")), min(took("all"))
        if n and one * LESS < every:
            break
    print(f"one of 1000 rows took {one:.0f} ms, all of them {every:.0f} ms")
    app.expect(one * LESS < every and one < 5000 * SLOW, f"one of 1000 rows took {one:.0f} ms, all of them {every:.0f} ms")


def places(app, box, near):
    a, b = box("a"), box("b")
    top = a[1] - 5
    near(a, (10, top + 5, 40, 40), "offset")
    near(b, (40, top, 40, 40), "offset does not move the next one")
    top += 50
    near(box("d"), (40, top + 20, 20, 20), "position")
    top += 70
    # One line: e at 30 of 60, g's top at 20 of 40, h's bottom at 10.
    near(box("e"), (0, top, 40, 60), "guide")
    near(box("f"), (40, top + 10, 40, 20), "guide of a view inside")
    near(box("h"), (80, top + 20, 40, 10), "the default of a guide")
    top += 70
    near(box("i"), (0, top + 15, 60, 30), "2 to 1")
    near(box("j"), (75, top, 30, 60), "1 to 2")
    near(box("k"), (80, top + 20, 80, 20), "wider than its frame")
    top += 70
    near(box("l"), (110, top, 10, 10), "overlay")
    near(box("m"), (0, top + 20, 20, 20), "background")
    big, small, n = [r[1] + r[3] for r in map(box, ("Big", "small", "n"))]
    app.expect(big > small + 3 and small > n + 1, f"on one baseline: {big} {small} {n}")
    near((box("o")[2], box("p")[2]), (170, 30), "priority")


def grids(app, box, near):
    x, y = 0, box("b")[1] - 10
    # Columns: 50, 60, 50; rows: 40, 30, 2, 20, 20.
    near(box("a"), (x, y + 10, 30, 20), "a")
    near(box("b"), (x + 60, y + 10, 60, 20), "b")
    near(box("c"), (x + 160, y, 20, 40), "c at the end of its column")
    near(box("e"), (x + 60, y + 45, 20, 20), "e at the top")
    near(box("f"), (x + 130, y + 45, 50, 30), "f")
    line = box("line")
    near((line[0], line[1], line[2]), (x, y + 80, 180), "a line takes the width but asks for none")
    near(box("wide")[2:], (120, 20), "over two columns")
    near(box("g"), (x + 80, y + 40 + 30 + 2 + 20 + 20, 20, 20), "anchored in the middle of its cell")
    app.shot("grids")
    app.tap_text("widen")
    app.wait_text("more")
    app.settle()
    near(box("line")[2:], (210, 2), "with a wider cell")


def reader(app, box, near):
    app.wait_text("w200 h60 x15 global below")
    near(box("half")[2:], (100, 10), "half")
    app.wait_text("seen 200")
    t, m = box("tab0"), box("mark")
    near((m[0], m[2]), (t[0], t[2]), "mark under the first")
    app.tap_text("tab2")
    app.settle()
    t, m = box("tab2"), box("mark")
    near((m[0], m[1], m[2]), (t[0], t[1] + t[3], t[2]), "mark under the last")
    app.shot("reader")
    app.tap_text("wider")
    app.wait_text("w300 h60 x15 global below")
    app.wait_text("seen 300")
    near(box("half")[2:], (150, 10), "half of more")


def edges(app, box, near, scale):
    height = int(re.search(r"\d+x(\d+)", app.cmd("display"))[1]) / scale
    under, inside, bar = box("under"), box("inside"), box("bar")
    near((under[1] + under[3],), (height,), "to the edge of the screen")
    near((inside[1] + inside[3],), (bar[1],), "the bar takes from the safe area")
    near((bar[3],), (50,), "bar")
    app.shot("edges")


def fit(app, box, near):
    app.tap_text("count 0")
    app.wait_text("count 1")
    a, b = box("a"), box("b")
    near((b[0], b[1]), (a[0], a[1] + 40), "one below the other")
    app.tap_text("turn")
    app.settle()
    app.wait_text("count 1")
    a, b = box("a"), box("b")
    near((b[0], b[1]), (a[0] + 40, a[1]), "side by side")
