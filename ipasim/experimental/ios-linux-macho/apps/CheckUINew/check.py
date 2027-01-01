"""What iOS 18 and 26 added to SwiftUI: each page is opened by its name."""
import time

GAPS = {
    "SwiftUI onPencilSqueeze: there is no Apple Pencil",
    "SwiftUI onPencilDoubleTap: there is no Apple Pencil",
    "SwiftUI writingToolsBehavior(.complete): there are no Writing Tools",
    "SwiftUI View.textInputSuggestions",
    "SwiftUI Image(systemName:variableValue:): all of the symbol is drawn",
    "SwiftUI Image.symbolVariableValueMode(.draw): the layers appear one by one",
}


def page(app, name):
    app.cmd("open checkuinew://" + name)
    app.settle()


def said(app, line):
    app.wait_for(line, lambda: [s for s in app.log if s.strip() == line])


def rect(app, identifier):
    return next(n.rect for n in app.nodes() if n.id == identifier)


def check(app):
    app.wait_text("page none")
    app.scale = app.pixels()[0] / 402
    for f in (texts, shapes, glass, sections, index, tabs, search, controls, worded, colors, snaps, finding, accepted, drawn, echoes):
        f(app)


def texts(app):
    page(app, "Texts")
    said(app, "lines 1, runs [3], letters [3, 3, 2]")
    app.wait_text("layouts 1 of 5")
    app.wait_text("font 31 true false 20 false true ")
    app.wait_text("2 hours")
    app.wait_text("0:00")
    app.shot("texts")
    s = app.scale
    high = {i: rect(app, i)[3] - rect(app, i)[1] for i in ("usual", "exact", "triple")}
    app.expect(abs(high["exact"] - 80 * s) <= 3 * s, f"two lines of 40 points: {high}")
    app.expect(high["triple"] > high["usual"] * 2, f"lines three times as far apart: {high}")
    x1, y1, x2, y2 = rect(app, "drawn")
    red = [p for p in app.region(x1, y1, x2, y2) if p[0] > 200 and p[1] < 100]
    app.expect(red, "the box that the renderer paints behind a run")


def shapes(app):
    page(app, "Shapes")
    app.shot("shapes")
    s = app.scale
    w, h, ch, rows = app.pixels()
    column = [r[w // 2 * ch:w // 2 * ch + 3] for r in rows]
    top = next(y for y, p in enumerate(column) if p[0] > 200 and p[1] < 100 and p[2] < 100)
    left = w / 2 - 100 * s
    # A radius of 40 with 10 between leaves 30: its corner is covered from 0.29 of that on, along the diagonal.
    app.expect(app.pixel(left + (10 + 5) * s, top + (10 + 5) * s)[0] > 200, "outside of the inner corner")
    app.expect(app.pixel(left + (10 + 13) * s, top + (10 + 13) * s)[2] > 200, "inside of the inner corner")


def glass(app):
    page(app, "Glass")
    app.wait_text("p2")
    app.shot("glass")
    app.tap_text("open")
    app.wait_text("second")
    app.settle()
    app.shot("glass-open")


def sections(app):
    page(app, "Sections")
    app.shot("sections")
    s = app.scale
    near, usual, moved = (app.wait_text(t).rect[0] for t in ("near 0", "usual", "moved"))
    app.expect(near - usual > 30 * s, f"margins of a section: {near}, {usual}")
    app.expect(abs(moved - usual - 34 * s) < 4 * s, f"an inset of 50 for 16: {moved}, {usual}")
    app.tap_text("Add near")
    app.wait_text("near 1")
    app.expect(app.wait_text("Add near").rect[1] > app.wait_text("near 1").rect[1], "the actions stay after the rows")


def index(app):
    page(app, "Index")
    app.wait_text("A row 0")
    app.shot("index")
    w, h = app.pixels()[:2]
    x1, y1, x2, y2 = next(n.rect for n in app.nodes() if n.desc == "Section index")
    app.expect(x2 > w - 10 * app.scale, "at the side of the list")
    app.tap((x1 + x2) // 2, int((y1 + y2) / 2 + 5 * 14 / 2 * app.scale - 2 * app.scale))
    app.wait_text("F row 9")
    # A finger goes along the letters: at once, and after a rest.
    x, y, step = (x1 + x2) // 2, (y1 + y2) / 2, 14 * app.scale
    for rest, ends in ((0, (2.5, -2.5)), (0.4, (-2.5, 2.5)), (0, (2.5, -0.5))):
        first, last = (int(y + e * step) for e in ends)
        app.cmd(f"touch down {x} {first}")
        time.sleep(rest)
        for k in range(1, 11):
            app.cmd(f"touch move {x} {first + (last - first) * k // 10}")
        app.cmd(f"touch up {x} {last}")
        app.settle()
        letter = "ABCDEF"[round(ends[1] + 2.5)]
        app.wait_text(f"{letter} row 0" if letter != "F" else "F row 9")
        app.expect(letter == "A" or not app.find("A row 0"), f"the list is at {letter}")
        app.expect(letter == "F" or not app.find("F row 9"), f"the list is at {letter}")


def tabs(app):
    page(app, "Tabs")
    app.wait_text("page one, two shown")
    app.shot("tabs")
    app.tap_text("hide two")
    app.wait_text("page one, two hidden")
    app.tap_text("Closed")
    app.settle()
    app.wait_text("page one, two hidden")
    app.tap_text("Search")
    app.wait_text("found ")
    app.type("ab")
    app.wait_text("found ab")
    app.shot("tabs-search")
    app.relaunch()
    page(app, "Tabs")
    app.wait_text("page one, two hidden")


def search(app):
    page(app, "Search")
    app.shot("search")
    h = app.pixels()[1]
    left = app.wait_text("left").rect
    field = app.wait_text("find a kind").rect
    app.expect(field[1] > h * 0.8 and abs(field[1] - left[1]) < 30 * app.scale, f"the field is in the bar at the bottom: {field}, {left}")
    app.tap_text("find a kind")
    app.settle()
    app.type("cat")
    app.wait_text("looking for cat")
    page(app, "Small")
    app.settle()
    app.shot("small")
    app.expect(not [n for n in app.nodes() if n.text == "find a kind"], "a button only")
    app.tap_text("Search")
    app.settle()
    app.type("dog")
    app.wait_text("looking for dog")


def controls(app):
    page(app, "Controls")
    app.shot("controls")
    app.wait_text("now")
    app.wait_text("middle")
    left, right = (app.wait_text(t).rect for t in ("left", "right"))
    app.expect(left[2] < right[0], f"step labels out of order: {left}, {right}")

    def green_tail(identifier):
        _, y1, x2, y2 = rect(app, identifier)
        tail = app.region(x2 - 25 * app.scale, y1, x2 - 10 * app.scale, y2)
        return any(g > 200 and r < 100 and b < 100 for r, g, b in tail)

    app.expect(not green_tail("stepped"), "neutral track should hide the appearance tint")
    start, _, end, _ = rect(app, "stepped")
    inset = 15 * app.scale
    for label, f in ((left, 0.25), (right, 0.75)):
        expected = start + inset + f * (end - start - 2 * inset)
        app.expect(abs((label[0] + label[2]) / 2 - expected) < 2 * app.scale, f"tick should line up with thumb at {expected}: {label}")
    a, b, c, d = rect(app, "bare")

    def red_at(fraction):
        x = a + fraction * (c - a)
        return any(r > 200 and g < 100 and blue < 100 for r, g, blue in app.region(x - 2, b, x + 2, d))

    app.expect(not red_at(0.1) and red_at(0.4) and not red_at(0.6), "track should fill from 0.25 to 0.5")
    x1, y1, x2, y2 = rect(app, "bounded")
    app.tap(x2 - 3, (y1 + y2) // 2)
    y = (y1 + y2) // 2
    app.cmd(f"touch down {(x1 + x2) // 2} {y}")
    for k in range(1, 9):
        app.cmd(f"touch move {(x1 + x2) // 2 + (x2 - x1) // 2 * k // 8} {y}")
    app.cmd(f"touch up {x2} {y}")
    app.wait_text("value 0.75")
    app.settle()
    app.expect(red_at(0.6), "track did not follow the new value")
    app.expect(green_tail("bounded"), "slider lost its appearance tint after changing value")
    app.expect(green_tail("stepped"), "removing the neutral value should restore the appearance tint")
    app.wait_text("pencil")
    app.tap_text("press")
    app.settle()
    app.expect(not green_tail("stepped"), "restoring the neutral value should hide the appearance tint again")
    for line in ("onPencilSqueeze: there is no Apple Pencil", "there are no Writing Tools"):
        app.expect(sum(line in s for s in app.log) == 1, f"said once: {line}")


def worded(app):
    page(app, "Worded")
    said(app, "wrapped true truncated false")
    app.shot("worded")
    s = app.scale
    plain, lowered = rect(app, "plain"), rect(app, "lowered")
    app.expect(abs((lowered[3] - lowered[1]) - 2 * (plain[3] - plain[1])) < 3 * s, f"the renderer says how large the text is: {plain}, {lowered}")

    def red(top, bottom):
        return any(r > 200 and g < 120 for r, g, _ in app.region(lowered[0], top, lowered[2], bottom))
    half = (lowered[1] + lowered[3]) // 2
    app.expect(not red(lowered[1], half - 2) and red(half, lowered[3]), "and draws in the lower half")
    app.expect(red(lowered[3] - int(4 * s), lowered[3]), "down to its end")

    def ink(identifier):
        """How far the letters are from the left and the right of a text 200 points wide."""
        x1, y1, x2, y2 = rect(app, identifier)
        w, _, ch, rows = app.pixels()
        x1, x2 = x1 - 2, x1 + int(200 * s)
        dark = [x for y in range(y1, y2) for x in range(x1, x2) if max(rows[y][x * ch:x * ch + 3]) < 90]
        return min(dark) - x1, max(dark) - x1
    app.expect(ink("by layout")[0] < 20 * s, f"lines begin at the left as the layout does: {ink('by layout')}")
    # The second line is the shorter one: at the left it ends before the first one does, at the right it begins after it.
    w, _, ch, rows = app.pixels()

    def second(identifier):
        x1, y1, x2, y2 = rect(app, identifier)
        dark = [x for y in range((y1 + y2) // 2, y2) for x in range(x1, x2) if max(rows[y][x * ch:x * ch + 3]) < 90]
        return min(dark) - x1, x2 - max(dark)
    a, b = second("by layout"), second("by words")
    app.expect(a[0] < 4 * s < a[1] and b[1] < 4 * s < b[0], f"or where their words begin: {a}, {b}")
    x1, y1, x2, y2 = rect(app, "turned")
    # From right to left the mark at the end stands at the left: one narrow stroke, then a gap.
    columns = [any(max(rows[y][x * ch:x * ch + 3]) < 120 for y in range(y1, y2)) for x in range(x1, x2)]
    first = columns.index(True)
    app.expect(not all(columns[first:first + int(7 * s)]), "the mark after the words stands before them")


def colors(app):
    page(app, "Colors")
    for text in ("darker true true true", "hdr true none", "ways 2 true false", "contexts true false true"):
        app.wait_text(text)
    x1, y1, x2, y2 = rect(app, "round")
    app.expect(app.pixel((x1 + x2) / 2, (y1 + y2) / 2)[2] > 200 and app.pixel(x1 + 4, y1 + 4)[0] > 200, "cut out by a shape with concentric corners")


def snaps(app):
    page(app, "Snaps")
    app.wait_text("page at 0")
    w = app.pixels()[0]
    y = app.wait_text("board 0").rect[1]
    app.cmd(f"swipe {w * 3 // 4} {y} {w // 2} {y} 100")
    app.settle()
    app.wait_text("page at 1")
    x1, _, x2, _ = app.wait_text("board 1").rect
    app.expect(abs((x1 + x2) / 2 - w / 2) < 3, f"a whole page on: {x1}, {x2}")


def finding(app):
    page(app, "Finding")
    app.wait_text("in none")
    app.tap_text("find")
    app.wait_text("in search")
    app.wait_text("Kinds")  # the title stays
    app.no_text("never")
    app.tap_text("select")
    app.type("cow")
    app.wait_text("cow dog")
    app.wait_text("at 3 3")
    app.tap_text("end")
    app.wait_text("at 7 7")
    for letter in "dx":
        app.type(letter)
        app.settle()
    app.wait_text("cow dogdx")
    app.wait_text("at 9 9")
    app.shot("finding")
    app.tap_text("stop")
    app.wait_text("in none")
    app.wait_text("at nothing")


def accepted(app):
    page(app, "Accepted")
    app.shot("accepted")
    for name, text in (("tapped", "tap"), ("both", "both"), ("glass", "glass 1")):
        app.tap_text(name)
        app.wait_text("said " + text)
    app.tap_text("off")
    app.wait_text("said glass 1")


def drawn(app):
    page(app, "Drawn")
    app.wait_text("layouts 1")
    app.shot("drawn")
    s = app.scale
    x1, y1, x2, y2 = rect(app, "boxed")

    def near(x, y, wanted):
        return any(wanted(p) for p in app.region(x - 3 * s, y - 1, x + 3 * s, y + 1))

    def is_red(p):
        return p[0] > 200 and p[1] < 120 and p[2] < 120
    app.expect(near(x1, (y1 + y2) / 2, is_red) and near(x2, (y1 + y2) / 2, is_red), "a box around the line that the overlay read")
    # Between an update and the next one nothing changes: a layout that is never the same as the one before asks for another update each time.
    app.expect(not [line for line in app.log if "changes state each time" in line], "the updates come to an end")
    x1, y1, x2, y2 = rect(app, "painted")
    third = (x2 - x1) // 3
    left, right = app.region(x1, y1, x1 + third, y2), app.region(x2 - third, y1, x2, y2)
    app.expect(any(r > 150 and b < 130 and g < 110 for r, g, b in left) and any(b > 150 and r < 130 and g < 150 for r, g, b in right), "a renderer draws in the colors of the text")
    app.expect(not any(max(p) < 40 for p in list(left) + list(right)), "and not in black")
    for name, says in (("painted", "painted"), ("untouched", "drawn")):
        app.tap_text(name)
        app.wait_text("said " + says)
    x1, y1, x2, y2 = rect(app, "picture")
    app.tap((x1 + x2) // 2, (y1 + y2) // 2)
    app.wait_text("said picture")
    # The link stands in a line that is higher than the others, below them.
    for name, says in (("linked", "end"), ("limited", "limited end")):
        x1, y1, x2, y2 = rect(app, name)
        _, _, n, lines = app.pixels()
        blue = [(x, y) for y in range(y1, y2, 2) for x in range(x1, x2, 2) if lines[y][x * n + 2] > 200 and lines[y][x * n] < 90]
        app.expect(blue, "the link is seen in " + name)
        top, low = min(y for _, y in blue), max(y for _, y in blue)
        for y in (top + 8, low - 8):  # a line with one of its words each
            app.tap_text("untouched")
            app.wait_text("said drawn")
            row = [x for x, k in blue if abs(k - y) <= 6]
            app.tap((min(row) + max(row)) // 2, y)
            app.wait_text("said " + says)


def echoes(app):
    page(app, "Echoes")
    app.wait_text("appeared 1 started 1")
    app.shot("echoes")
    s = app.scale
    x1, top, x2, _ = rect(app, "stripes")
    app.expect(top > 40 * s, f"below the bar with the time: {top}")

    def above(y):
        return app.pixel((x1 + x2) // 2 - 100 * s, top - y * s)
    r, g, b = above(10)[:3]
    app.expect(r > 200 and b < 120, f"the view goes on above itself: {(r, g, b)}")
    app.tap_text("Green")
    app.settle()
    r, g, b = above(10)[:3]
    app.expect(g > 150 and r < 120, f"and shows what became of it: {(r, g, b)}")
    app.wait_text("appeared 1 started 1")
    app.tap_text("Off")
    app.settle()
    app.expect(min(above(10)[:3]) > 230, "off")
