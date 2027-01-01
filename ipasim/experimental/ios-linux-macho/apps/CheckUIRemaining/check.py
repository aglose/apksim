"""What was left out of SwiftUI for a long time: each page is opened by its name, on an iPhone and, for what is wide, on an iPad."""

GAPS = set()


def page(app, name):
    app.cmd("open checkuiremaining://" + name)
    app.settle()


def rect(app, identifier):
    return next(n.rect for n in app.nodes() if n.id == identifier)


def tops(app, *texts):
    """Where the texts begin, from the top."""
    return [app.wait_text(t).rect[1] for t in texts]


class Picture:
    """The colours of a page, read once: places are parts of the view with an identifier."""

    def __init__(self, app):
        self.app, (self.w, self.h, self.ch, self.rows) = app, app.pixels()

    def at(self, x, y):
        return tuple(self.rows[int(y)][int(x) * self.ch:int(x) * self.ch + 3])

    def inside(self, identifier, fx, fy):
        x1, y1, x2, y2 = rect(self.app, identifier)
        return self.at(x1 + (x2 - x1) * fx, y1 + (y2 - y1) * fy)

    def expect(self, identifier, fx, fy, color, what, off=12):
        c = self.inside(identifier, fx, fy)
        self.app.expect(all(abs(a - b) <= off for a, b in zip(c, color)), f"{identifier}, {what}: {c} for {color}")


RED, BLUE, YELLOW, GREEN = (255, 59, 48), (0, 122, 255), (255, 204, 0), (52, 199, 89)


def start(app, *device):
    if device:
        app.relaunch(*device)
    app.wait_text("page none")
    app.scale = app.pixels()[0] / (1024 if device else 402)


def check(app):
    start(app)
    for f in (fitting, people, tree, title, loose, edges, blends, layers, plates, moves, minimized, named, halves, written, fitting):
        f(app)
    start(app, "--device", "iPad")
    for f in (columns, wide_tree, title, inspected, sides):
        f(app)


def people(app):
    page(app, "People")
    a, b, c = tops(app, "Ann", "Bo", "Cleo")
    app.expect(a < b < c, "in the order of their names")
    app.expect(not app.find("Oslo") and not app.find("52 years"), "an iPhone shows the first column")
    app.shot("people")
    app.tap_text("Pick")
    app.tap_text("Bo")
    app.wait_text("picked Bo, by up")


def tree(app):
    page(app, "Tree")
    app.expect(not app.find("Mid"), "folded at first")
    x1, y1, x2, y2 = app.wait_text("Old").rect
    app.tap(x1 - 16 * app.scale, (y1 + y2) / 2)
    mid = app.wait_text("Mid").rect
    app.settle()
    app.expect(app.wait_text("Mid").rect[0] > app.wait_text("Solo").rect[0], f"deeper than the first level: {mid}")
    app.expect(not app.find("Young"), "the level below stays folded")
    x1, y1, x2, y2 = app.wait_text("Mid").rect
    app.tap(x1 - 16 * app.scale, (y1 + y2) / 2)
    app.wait_text("Young")
    app.settle()
    app.shot("tree")
    old, mid, young, solo = tops(app, "Old", "Mid", "Young", "Solo")
    app.expect(old < mid < young < solo, "each below what it belongs to")
    x1, y1, x2, y2 = app.wait_text("Old").rect
    app.tap(x1 - 16 * app.scale, (y1 + y2) / 2)
    app.no_text("Mid")
    app.expect(not app.find("Young"), "all that is below is folded away")
    x1, y1, x2, y2 = app.wait_text("Cleo").rect
    app.tap(x1 - 16 * app.scale, (y1 + y2) / 2)
    app.wait_text("open yes")
    app.wait_text("Ann")


def title(app):
    page(app, "Title")
    app.wait_text("called Notes, nothing")
    app.tap_text("Notes")
    app.wait_text("Copy it")
    app.shot("title-menu")
    app.tap_text("Copy it")
    app.wait_text("called Notes, copied")
    app.tap_text("Notes")
    app.tap_text("Rename")
    app.shot("title-rename")
    app.type("Plans")
    app.cmd("key ENTER")
    app.settle()
    app.wait_text("called Plans, copied")
    app.wait_text("Plans")


def loose(app):
    page(app, "Loose")
    x1, y1, x2, y2 = app.wait_text("row two").rect
    w, y = app.pixels()[0], (y1 + y2) // 2
    app.cmd(f"swipe {int(w * .8)} {y} {int(w * .45)} {y} 300")
    app.settle()
    app.shot("loose")
    app.tap_text("Drop")
    app.no_text("row two")
    app.settle()
    one, three = tops(app, "row one", "row three")
    app.expect(abs(three - one - 68 * app.scale) < 3 * app.scale, f"the next row is in its place: {one}, {three}")


def edges(app):
    page(app, "Edges")
    app.shot("edges")
    x1, y1, x2, y2 = app.wait_text("line 0").rect
    p = Picture(app)
    column = [p.at(p.w / 2, y) for y in range(int(y1 - 30 * app.scale), int(y2))]
    app.expect([c for c in column if c[0] > 200 and c[1] < 190 and c[2] < 190], "a red line above the first row")
    # Behind a hard edge the rows go away at once: right below the bar they are as clear as anywhere.
    app.cmd(f"swipe {p.w // 2} {int(p.h * .7)} {p.w // 2} {int(p.h * .4)} 300")
    app.settle()
    app.expect(not app.find("line 0"), "scrolled")
    app.shot("edges-scrolled")


def blends(app):
    page(app, "Blends")
    app.wait_for("the curves", lambda: "inverse true true" in app.log)
    app.shot("blends")
    p = Picture(app)
    p.expect("darker", .5, .5, (77, 77, 77), "0.8 and 0.5 of white")
    app.expect(p.inside("clear", .5, .02)[1] > 100, f"a blur lets the back through at its edge: {p.inside('clear', .5, .02)}")
    p.expect("opaque", .5, .02, RED, "an opaque one does not")
    p.expect("opaque", .02, .02, RED, "nor in its corner")
    p.expect("within", .5, .05, RED, "the first colour", 20)
    app.expect(p.inside("within", .5, .95)[0] > 220, f"a tenth of the gradient: {p.inside('within', .5, .95)}")


def layers(app):
    page(app, "Layers")
    app.shot("layers")
    p = Picture(app)
    p.expect("inner", .5, .5, YELLOW, "the middle")
    app.expect(p.inside("inner", .12, .5)[0] < 170, f"the shadow is inside: {p.inside('inner', .12, .5)}")
    p.expect("inner", .05, .5, (255, 255, 255), "and not outside")
    p.expect("backdrop", .25, .25, RED, "above the layer")
    p.expect("backdrop", .25, .75, (0, 196, 207), "what is behind, inverted")
    p.expect("backdrop", .75, .75, (255, 133, 0), "what is behind, inverted")
    p.expect("tiled", .02, .5, GREEN, "the end of a tile")
    p.expect("tiled", .10, .5, (0, 0, 0), "from 5 points on")
    p.expect("tiled", .20, .5, GREEN, "from 15 points on")
    p.expect("apart", .3, .5, (255, 255, 255), "the shape")
    p.expect("apart", .7, .5, (128, 30, 24), "its shadow, multiplied with the grey behind")


def plates(app):
    page(app, "Plates")
    app.shot("plates")
    for name, n in (("Glass 0", 1), ("Prominent", 11), ("Clear", 111)):
        app.tap_text(name)
        app.wait_text(f"Glass {n}")
    app.wait_text("a material")
    app.wait_text("no material")
    # What is behind shines through: the plate is not one flat colour.
    x1, y1, x2, y2 = app.wait_text("Glass 111").rect
    p = Picture(app)
    app.expect(p.at((x1 + x2) / 2, y1 - 4 * app.scale) != (255, 255, 255), "a plate with something behind")


def place(app):
    app.settle()
    t = app.wait_for("where it is", lambda: next((n.text for n in app.nodes() if n.text.startswith("at ")), None))
    return int(t.split()[1].replace(",", "")), t.split()[2]


def moves(app):
    page(app, "Moves")
    app.expect(place(app) == (0, "idle"), f"at first {place(app)}")
    w, h = app.pixels()[:2]
    app.tap_text("end")
    last, _ = place(app)
    app.expect(last > 3000, f"at the end: {last}")
    app.tap_text("more")
    app.expect(place(app)[0] == last + 400, f"the end stays in sight as it grows: {place(app)}, {last}")
    app.tap_text("quietly")
    app.expect(place(app)[0] == last + 400, f"but not in an update that forbids it: {place(app)}, {last + 400}")
    app.tap_text("stop")
    app.expect(place(app) == (100, "idle"), f"to a place: {place(app)}")
    ends = {}
    for name in ("stop", "go on"):
        b = app.wait_text(name).rect
        app.cmd(f"swipe {w // 2} {int(h * .6)} {w // 2} {int(h * .2)} 60")
        app.cmd(f"tap {(b[0] + b[2]) // 2} {(b[1] + b[3]) // 2}")
        ends[name] = place(app)[0]
    app.expect(ends["stop"] == 100, f"a jump ends the move: {ends}")
    app.expect(ends["go on"] > 140, f"or it goes on from there: {ends}")


def minimized(app):
    page(app, "Minimized")
    app.shot("minimized")
    app.expect(not [n for n in app.nodes() if n.text == "find a kind"], "a button only")
    app.tap_text("Search")
    app.shot("minimized-open")
    app.type("moss")
    app.wait_text("looking for moss")


def named(app):
    page(app, "Named")
    x1, y1, x2, y2 = rect(app, "target")
    app.tap((x1 + x2) / 2, (y1 + y2) / 2)
    app.wait_text("moved 30 20 true")


def halves(app):
    page(app, "Halves")
    app.shot("halves")
    a, b = rect(app, "first"), rect(app, "second")
    high = b[3] - a[1]
    app.expect(a[3] <= b[1] + 1 and abs((a[3] - a[1]) / high - .25) < .02, f"a quarter above the rest: {a}, {b}")
    page(app, "Over")
    app.shot("over")
    a, b = rect(app, "first"), rect(app, "second")
    app.expect(a[1] < b[3] and b[1] < a[3], f"one over the other: {a}, {b}")


def written(app):
    page(app, "Written")
    app.wait_text("plain words:")
    x1, y1, x2, y2 = rect(app, "editor")
    app.tap((x1 + x2) / 2, (y1 + y2) / 2)
    app.tap_text("Choose")
    app.cmd("key b cmd")
    app.wait_text("plain:b| words:")
    app.cmd("key i cmd")
    app.wait_text("plain:bi| words:")
    app.settle()
    app.shot("written")
    app.tap_text("Underline")  # over the keyboard
    app.wait_text("plain:biu| words:")
    app.tap_text("Bold")
    app.wait_text("plain:iu| words:")
    # Random input can shorten the text below the five characters Choose normally selects.
    app.cmd("key a cmd")
    app.type("Milk")
    app.wait_text("Milk")
    app.tap_text("Choose")
    app.type("Tea")
    app.wait_text("Tea")


def fitting(app):
    page(app, "Fitting")
    app.shot("fitting")
    nodes = app.nodes()
    inside = {n.id: next(t.text for t in nodes if t.text and t.rect[1] == n.rect[1]) for n in nodes if n.id}  # what is said there
    app.expect(inside["date 300"] == "Tuesday, September 23", f"all of it: {inside['date 300']}")
    app.expect(inside["date 110"] == "Tue, Sep 23", f"abbreviated: {inside['date 110']}")
    app.expect(len(inside["date 60"]) < 8, f"the narrowest: {inside['date 60']}")
    app.expect(inside["fixed"] == "Tuesday, September 23", "no other one")
    app.wait_text("5 km")
    high = {i: rect(app, i)[3] - rect(app, i)[1] for i in ("thai", "usual")}
    app.expect(high["thai"] > high["usual"], f"a line has room for Thai: {high}")
    app.wait_text("Fuel")
    b = app.wait_text("Open").rect
    app.cmd(f"tap {(b[0] + b[2]) // 2} {(b[1] + b[3]) // 2}")
    for k in range(4):
        app.shot(f"fitting-{k}")
    app.shot("fitting-open")
    app.settle()
    app.wait_text("note")
    app.shot("fitting-opened")
    app.tap_text("Close")
    app.no_text("note")


# ---- On an iPad ----
def columns(app):
    page(app, "People")
    app.shot("pad-people")
    name, age, town = (app.wait_text(t).rect for t in ("Name", "Age", "Town"))
    ann, years, oslo = (app.wait_text(t).rect for t in ("Ann", "52 years", "Oslo"))
    app.expect(abs(name[0] - ann[0]) < 3 and abs(town[0] - oslo[0]) < 3, "columns begin with their headers")
    app.expect(abs(age[2] - years[2]) < 3 * app.scale, f"numbers end with theirs: {age}, {years}")
    app.tap_text("Age")
    app.wait_text("picked , by up up")  # by the names where the ages are the same
    bo, cleo, ann = tops(app, "Bo", "Cleo", "Ann")
    app.expect(bo < cleo < ann, "in the order of their age")
    app.tap_text("Age")
    app.wait_text("picked , by down up")
    bo, cleo, ann = tops(app, "Bo", "Cleo", "Ann")
    app.expect(ann < cleo < bo, "the other way round")
    app.tap_text("Pick")
    app.tap_text("Lima")
    app.wait_text("picked Bo, by down up")
    app.shot("pad-people-picked")
    app.tap_text("No towns")
    app.no_text("Oslo")
    app.expect(not app.find("Town"), "its header is gone too")
    app.tap_text("No towns")
    app.wait_text("Oslo")


def wide_tree(app):
    page(app, "Tree")
    x1, y1, x2, y2 = app.wait_text("Old").rect
    app.tap(x1 - 12 * app.scale, (y1 + y2) / 2)
    app.wait_text("aged 50")
    app.settle()
    app.shot("pad-tree")
    x1, y1, x2, y2 = app.wait_text("Cleo").rect
    app.tap(x1 - 12 * app.scale, (y1 + y2) / 2)
    app.wait_text("open yes")
    app.wait_text("Oslo")  # a column that is there while the rows are open


def inspected(app):
    page(app, "Named")
    app.wait_text("alone")
    app.cmd("key i ctrl cmd")
    app.settle()
    app.wait_text("inspected")
    app.shot("pad-inspector")
    app.wait_text("inside")


def sides(app):
    page(app, "Halves")
    app.shot("pad-halves")
    a, b = rect(app, "first"), rect(app, "second")
    app.expect(a[3] <= b[1] + 1, f"the axes that the style allows: {a}, {b}")
