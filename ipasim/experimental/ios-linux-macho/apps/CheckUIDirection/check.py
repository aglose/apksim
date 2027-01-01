"""From right to left, with the user's text size, with the screen on its side, and in other digits: each page is opened by its name."""
import re


def page(app, name):
    app.cmd("open checkuidirection://" + name)
    app.settle()


def fills(app):
    page(app, "Fills")
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def red(name, x):
        a, b, _, d = app.find(name).rect
        r, g, *_ = app.pixel(a + (110 + x) * scale, (b + d) / 2)
        return r > 150 and g < 120

    def look(wanted):
        app.settle()
        for name in ("gradient", "radial", "scaled", "visual", "slider", "progress", "gauge"):
            got = [red(name, 20), red(name, 180)]
            app.expect(got == wanted, f"red at the left and the right of {name}: {got}")

    look([True, False])

    def half(name):
        """How much red is in the left and in the right half of the symbol."""
        a, b, _, d = app.find(name).rect
        sides = [app.region(a + (110 + x) * scale, b, a + (210 + x) * scale, d) for x in (0, 100)]
        return [sum(n for (r, g, *_), n in s.items() if r > 150 and g < 120) for s in sides]

    def halves():
        return half("symbol") + half("word")

    before = halves()
    app.expect(abs(before[0] - before[1]) > 50 and abs(before[2] - before[3]) > 50, f"symbols that are not the same in a mirror: {before}")
    app.tap_text("Turn")
    look([False, True])
    after = halves()
    app.expect(all(abs(x - y) < 50 for x, y in zip(after, (before[1], before[0], before[3], before[2]))), f"symbols that point forward have turned: {before} {after}")
    app.tap_text("Turn")
    look([True, False])
    app.expect(halves() == before, "and back")


def leaves(app):
    page(app, "Leaves")
    app.wait_text("leaf 0")

    def swipe(way):
        width, height = app.pixels()[:2]
        x, y = width // 2, height * 2 // 3
        app.cmd(f"swipe {x - way * width // 3} {y} {x + way * width // 3} {y} 200")
        app.settle()

    swipe(1)
    app.wait_text("at 1")
    app.wait_text("leaf 1")
    app.cmd("rotate left")
    app.settle()
    app.wait_text("at 1")
    app.wait_text("leaf 1")
    app.cmd("rotate portrait")
    app.settle()
    swipe(-1)
    app.wait_text("at 0")
    app.tap_text("Last")
    app.settle()
    app.wait_text("leaf 2")
    app.tap_text("Turn")
    app.settle()
    app.wait_text("leaf 2")
    swipe(1)
    app.wait_text("at 1")


def around(app):
    page(app, "Around")
    app.wait_text("root right xLarge high")
    app.tap_text("Further")
    app.wait_text("page right xLarge high")
    app.settle()
    width, height = app.pixels()[:2]
    app.cmd(f"swipe {width - 2} {height // 2} {width // 4} {height // 2} 200")
    app.wait_text("root right xLarge high")
    app.no_text("page right xLarge high")
    app.tap_text("Sheet")
    app.wait_text("sheet right xLarge high")
    app.settle()
    app.cmd("rotate left")
    app.wait_text("sheet right xLarge low")
    app.cmd("rotate portrait")
    app.wait_text("sheet right xLarge high")
    app.cmd("text-size accessibility-large")
    app.wait_text("sheet right xLarge high")
    app.cmd("text-size large")
    app.tap_text("Close")
    app.settle()


def digits(app):
    page(app, "Digits")
    for text in ("١٢", "١:٠٠:٠٠", "٢٨"):
        app.wait_text(text)
    own = [n.text for n in app.nodes() if n.text and re.search("[0-9]", n.text)]
    app.expect(not own, f"no other digits: {own}")


def rows(app):
    page(app, "Rows")
    app.shot("rows")
    w, scale = app.pixels()[0], app.pixels()[0] / 393

    def sides(text):
        x1, _, x2, _ = app.wait_text(text).rect
        return x1, w - x2
    for text in ("done nothing", "further", "group", "slides", "many"):
        a, b = sides(text)
        app.expect(b < a, f"{text} begins at the right: {a} from the left, {b} from the right")
    for text in ("tool", "3"):
        a, b = sides(text)
        app.expect(a < b, f"{text} stands at the end, on the left: {a} from the left, {b} from the right")

    def ink(text):
        """What is drawn at the left end of a row, where its arrow is."""
        _, y1, _, y2 = app.wait_text(text).rect
        return sum(n for c, n in app.region(16 * scale, y1, 50 * scale, y2).items() if min(c) < 235)
    app.expect(ink("further") > 10 and ink("group") > 10 and ink("slides") == 0, "an arrow on the left of what leads on or opens")
    app.tap_text("group")
    app.wait_text("inside")

    def slide(way, label, done):
        _, y1, _, y2 = app.wait_text("slides").rect
        y = (y1 + y2) // 2
        app.cmd(f"drag {w // 2} {y} {w // 2 + way * w // 4} {y} 300")
        app.settle()
        app.tap_text(label)
        app.wait_text("done " + done)
        app.settle()
    slide(1, "Bin", "bin")
    slide(-1, "Pin", "pin")
    app.cmd("text-size accessibility-large")
    app.settle()
    app.shot("rows-large")
    app.wait_text("done pin")
    app.cmd("text-size large")


def tabs(app):
    page(app, "Tabs")
    app.wait_text("١٢")
    app.shot("tabs")

    def order():
        return app.wait_text("One").rect[0] - app.wait_text("Two").rect[0]
    app.expect(order() > 0, "the first tab is at the right")
    app.tap_text("Turn")
    app.settle()
    app.expect(order() < 0, "and at the left again")


def points(app):
    page(app, "Points")
    scale = app.pixels()[0] / 393
    app.tap_text("corner")
    corner, at = app.wait_text("corner").rect, app.wait_text("at corner").rect
    app.shot("popover")
    middle = app.pixels()[0] / 2
    app.expect((at[0] + at[2]) / 2 < middle and at[1] >= corner[3], f"below the lower left corner: {at}, {corner}")
    app.cmd("back")
    app.no_text("at corner")
    app.settle()
    app.tap_text("side")
    at = app.wait_text("at side").rect
    app.shot("popover-side")
    # UNDOCUMENTED on a phone which side of the view an edge of the popover is: here the arrow is on the named edge of the popover.
    app.expect(at[2] < middle - 60 * scale, f"at the left, its arrow where it begins: {at}")
    app.cmd("back")
    app.no_text("at side")


def frames(app):
    """What an app puts at a frame that it was told is there, from right to left as well."""
    page(app, "Frames")
    app.shot("frames")
    w, _, channels, lines = app.pixels()
    scale = w / 393

    def color(x, y):
        r, g, b = lines[int(y)][int(x) * channels:int(x) * channels + 3]
        return "red" if r > b + 60 else "blue" if b > r + 60 else "other"
    x1, y1, x2, y2 = app.wait_text("marked").rect
    got = [color(x, y2 - 4) for x in (x1 + 4, x2 - 4, x1 - 6 * scale, x2 + 6 * scale)]
    app.expect(got == ["red", "red", "other", "other"], f"a view at the frame of another one: {got} around {(x1, y1, x2, y2)}")
    row = {i: next(n.rect for n in app.nodes() if n.id == i) for i in ("offset", "effect", "extended")}

    def red(i):
        x1, y1, x2, y2 = row[i]
        xs = [x for x in range(0, w, 2) if color(x, (y1 + y2) // 2) == "red"]
        return min(xs, default=None), max(xs, default=None)
    app.expect(red("offset") == red("effect") != (None, None), f"an effect moves as offset does: {red('offset')}, {red('effect')}")
    first, second, third = (app.wait_text(f"p{i}").rect for i in range(3))
    y = (first[1] + first[3]) // 2
    app.expect(first[0] > second[0] > third[0], "the plates begin at the right")
    app.expect(color((second[2] + first[0]) // 2, y) == "red", "one plate behind two, also between them")
    app.expect(color((third[2] + second[0]) // 2, y) == "other", "and not beside them")
    _, y1, x2, y2 = row["extended"]
    app.expect(x2 < w - 40 * scale, f"room at the right: {x2}")
    app.expect(color(x2 + 10 * scale, (y1 + y2) // 2) == "red", "the view goes on there as it ends there")


def check(app):
    for f in (fills, leaves, around, digits, rows, tabs, points, frames):
        f(app)
