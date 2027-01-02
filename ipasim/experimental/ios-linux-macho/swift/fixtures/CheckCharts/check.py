"""Charts as an app uses it: each page is opened by its name, and what is drawn is measured in pixels, 2 for a point."""
import os
import re
import time

GAPS = {"Charts: a logarithmic scale from zero or less"}
SLOW = float(os.environ.get("APKSIM_TEST_SLOW", "1"))
BLUE, RED, GREEN, ORANGE = (0, 122, 255), (255, 59, 48), (52, 199, 89), (255, 149, 0)
DARK = {"blue": (10, 132, 255), "green": (48, 209, 88)}


def page(app, name):
    app.cmd("open checkcharts://" + name)
    app.settle()
    app.wait_text("page " + name)
    app.shot(name)


def marks(app):
    """The marks of a page as VoiceOver finds them: (label, value, rectangle)."""
    return [(n.text, n.desc, n.rect) for n in app.nodes() if n.role == "UIAccessibilityElement"]


def texts(app, inside=None):
    return [n.text for n in app.nodes() if n.role == "StaticText" and (not inside or (inside[0] <= n.rect[1] < inside[1])) and not n.text.startswith("page ")]


def near(a, b, by=8):
    return all(abs(x - y) <= by for x, y in zip(a, b))


def label(app, text, below=0):
    """Where a text of an axis, a legend or a title is, the first below a line."""
    return app.wait_for(f"{text!r} below {below}", lambda: sorted((n.rect for n in app.nodes() if n.role == "StaticText" and n.text == text and n.rect[1] >= below), key=lambda r: r[1]))[0]


class Look:
    """One picture of the page, asked many times."""
    def __init__(self, app):
        self.app, (self.w, self.h, self.ch, self.rows) = app, app.pixels()

    def at(self, x, y):
        return tuple(self.rows[int(y)][int(x) * self.ch:int(x) * self.ch + 3])

    def expect(self, x, y, color, what):
        got = self.at(x, y)
        self.app.expect(near(got, color), f"{what} at {int(x)},{int(y)}: {got}, not {color}")

    def middle(self, rect, color, what):
        self.expect((rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2, color, what)


def bars(app):
    page(app, "Bars")
    m = marks(app)
    app.expect([x[:2] for x in m] == [("North", "Sold: 5"), ("South", "Sold: 9"), ("West", "Sold: 7")] * 2, f"the marks: {m}")
    for a, b in ((m[0], m[1]), (m[0], m[2])):  # as high as the numbers say, on one line
        app.expect(a[2][3] == b[2][3], "the bars stand on one line")
        high = [r[2][3] - r[2][1] for r in (a, b)]
        want = [float(r[1].split(": ")[1]) for r in (a, b)]
        app.expect(abs(high[0] / high[1] - want[0] / want[1]) < 0.02, f"heights {high} for {want}")
    app.expect(all(r[2][2] - r[2][0] == 40 for r in m[3:]), "20 points wide")
    look = Look(app)
    for r in m:
        look.middle(r[2], BLUE if r in m[:3] else RED, r[0])
    look.expect(m[3][2][0] + 1, m[3][2][1] + 1, (255, 255, 255), "the round corner")
    top = m[0][2][1] - 100, m[0][2][3] + 60
    app.expect(texts(app, top)[:6] == ["North", "South", "West", "0", "5", "10"], f"the axes: {texts(app, top)}")


def lying(app):
    page(app, "Lying")
    m = marks(app)
    app.expect(m[0][2][0] == m[1][2][0] and m[0][2][1] < m[1][2][1] < m[2][2][1], "the bars begin at one line, the first on top")
    one, two, last = m[3:6]
    app.expect(one[2][1] == last[2][1] and one[2][1] < two[2][1], "two bars of one job in a row")
    app.expect(one[2][2] < last[2][0], "and one after the other")
    row = m[6:]
    app.expect(len(row) == 5 and len({r[2][1] for r in row}) == 1, "a chart of one direction has one row")
    ends = sorted((r[2][0], r[2][2]) for r in row)
    app.expect(all(abs(a[1] - b[0]) <= 2 for a, b in zip(ends, ends[1:])), f"stacked without holes: {ends}")


def stacks(app):
    page(app, "Stacks")
    m, look = marks(app), Look(app)
    tea, cake, bread, below = (m[i][2] for i in (0, 2, 4, 5))
    app.expect(abs(tea[1] - cake[3]) <= 1 and abs(cake[1] - bread[3]) <= 1, "one on the other, the first at the bottom")
    app.expect(below[1] == tea[3], "a value below zero hangs from the line")
    for r, c in ((tea, BLUE), (cake, GREEN), (bread, ORANGE), (below, ORANGE)):
        look.middle(r, c, "a part of a stack")
    all_ = m[6:11]
    tops = [min(r[2][1] for r in all_ if r[0] == s) for s in ("North", "South")]
    app.expect(tops[0] == tops[1], "normalized stacks are equally high")
    side = [r[2] for r in m[11:] if r[0] == "North"]
    app.expect(len(side) == 3 and side[0][2] <= side[1][0] and side[1][2] <= side[2][0], f"side by side: {side}")
    app.expect([t for t in texts(app) if t in ("Tea", "Cake", "Bread")] == ["Tea", "Cake", "Bread"] * 3, "a legend each, in the order of the data")


def lines(app):
    page(app, "Lines")
    m, look = marks(app), Look(app)
    for _, _, r in m[:7]:
        look.middle(r, BLUE, "the line of the hill")
    for _, _, r in m[7:14]:
        look.middle(r, GREEN, "the line of the lake")
    a, b = m[0][2], m[1][2]
    look.expect((a[0] + a[2] + b[0] + b[2]) / 4, (a[1] + a[3] + b[1] + b[3]) / 4, BLUE, "half between two values")
    r = m[14 + 7][2]  # the lake's symbols are squares: a corner of one is full
    x, y = (r[0] + r[2]) / 2, (r[1] + r[3]) / 2
    look.expect(x + 6 - 1, y - 6 + 1, GREEN, "the corner of a square")
    app.expect(not [t for t in texts(app, (820, 1100)) if t not in ("Hill", "Lake")], f"no axes: {texts(app, (820, 1100))}")


def curves(app):
    page(app, "Curves")
    m, look = marks(app), Look(app)
    ways = ["linear", "monotone", "cardinal", "catmullRom", "start", "center", "end"]
    app.expect(len(m) == 7 * 14, f"{len(m)} marks")
    mid = lambda r: ((r[0] + r[2]) / 2, (r[1] + r[3]) / 2)
    for n, w in enumerate(ways):
        # The second and the third value, at 6 and at 3, and what is half way between them.
        (x1, y1), (x2, y2) = (mid(m[n * 14 + 2 * i][2]) for i in (1, 2))
        near_, far, x = (x1 * 0.8 + x2 * 0.2), (x1 * 0.2 + x2 * 0.8), (x1 + x2) / 2
        def is_line(x, y):
            return any(near(look.at(x, y + d), BLUE, 90) for d in (-1, 0, 1))
        want = {"start": (y2, y2), "end": (y1, y1), "center": (y1, y2)}.get(w)
        if want:
            app.expect(is_line(near_, want[0]) and is_line(far, want[1]), f"{w}: the steps")
        else:
            app.expect(is_line(x, (y1 + y2) / 2), f"{w}: through the middle")
            straight = is_line(near_, y1 * 0.8 + y2 * 0.2)
            app.expect(straight == (w == "linear"), f"{w}: straight is {straight}")


def areas(app):
    page(app, "Areas")
    m, look = marks(app), Look(app)
    for part, name in enumerate(("standard", "normalized", "center")):
        hill, lake = (m[part * 14 + k * 7 + 3][2] for k in (0, 1))  # at the hour 3
        app.expect(abs(hill[1] - lake[3]) <= 1, f"{name}: one on the other {hill} {lake}")
        look.middle((hill[0] - 6, *hill[1:]), BLUE, name + ", hill")
        look.middle((lake[0] - 6, *lake[1:]), GREEN, name + ", lake")
    whole = [m[14 + i][2][3] - m[21 + i][2][1] for i in range(7)]
    app.expect(max(whole) - min(whole) <= 1, f"normalized is equally high: {whole}")
    ups = [m[28 + i][2][3] + m[35 + i][2][1] for i in range(7)]
    app.expect(max(ups) - min(ups) <= 4, f"around the middle: {ups}")


def points(app):
    page(app, "Points")
    m, look = marks(app), Look(app)
    for n, (name, value, r) in enumerate(m[:16]):
        if name in ("circle", "square", "diamond", "pentagon"):
            look.expect((r[0] + r[2]) / 2, (r[1] + r[3]) / 2 + 6, BLUE if n % 2 == 0 else (255, 255, 255), f"{name} {n}")
    areas_ = [r[2][2] - r[2][0] for r in m[22:] if r[1].startswith("Height: ")]
    app.expect(areas_[0] < areas_[1], f"a greater value, a greater point: {areas_}")
    x = [(r[2][0] + r[2][2]) / 2 for r in m if r[0] == "3"]
    app.expect(any(near(look.at(x[0], y), (255, 204, 0), 30) for y in range(860, 1100)), "a view as a symbol")


def rules(app):
    page(app, "Rules")
    m, look = marks(app), Look(app)
    goal = next(r for r in m if "6" in r[0] + r[1] and "Goal" in r[0] + r[1])[2]
    app.expect(goal[2] - goal[0] > 500, f"a rule goes over the whole plot: {goal}")
    y = (goal[1] + goal[3]) / 2
    for x in (goal[0] + 10, (goal[0] + goal[2]) / 2 + 30, goal[2] - 10):
        look.expect(x, y, RED, "the goal")
    ann, bob = m[-2][2], m[-1][2]
    look.middle(ann, BLUE, "Ann")
    look.middle(bob, ORANGE, "Bob")
    app.expect(ann[0] < bob[0] < ann[2] < bob[2] and ann[1] < bob[1], "the spans")


def heat(app):
    page(app, "Heat")
    m, look = marks(app), Look(app)
    blues = [look.at((r[2][0] + r[2][2]) / 2, (r[2][1] + r[2][3]) / 2)[0] for r in m[:9]]
    app.expect(all(a > b for a, b in zip(blues, blues[1:])), f"darker with the number: {blues}")
    app.expect({"0", "8"} <= set(texts(app)), "the ends of the legend's strip")
    box, wide = m[9][2], m[10][2]
    app.expect(wide[2] - wide[0] == 60 and wide[3] - wide[1] == 80, f"the size in points: {wide}")
    look.middle(box, RED, "the box")


def sectors(app):
    page(app, "Sectors")
    m, look = marks(app), Look(app)
    rent, food, fun = (r[2] for r in m[:3])
    cx, cy, r = rent[0], (rent[1] + rent[3]) / 2, rent[2] - rent[0]
    look.expect(cx + r / 2, cy, BLUE, "half of all is at the right")
    look.expect(cx - r / 2, cy + r / 2, GREEN, "clockwise from the top")
    look.expect(cx - r / 2, cy - r / 2, ORANGE, "the last one")
    ring = m[3][2]
    x, y, r = (m[4][2][0] + ring[2]) / 2, (ring[1] + ring[3]) / 2, (ring[2] - m[4][2][0]) / 2
    look.expect(x, y, (255, 255, 255), "the hole")
    look.expect(x, y - r * 0.8, (255, 255, 255), "between two of them")
    look.expect(x + r * 0.6, y - r * 0.55, BLUE, "the ring")
    app.cmd(f"touch down {int(x + r * 0.8)} {int(y - 20)}")
    app.wait_text(re.compile(r"^angle (2\d|1\d)$"))
    app.cmd(f"touch move {int(x - r * 0.6)} {int(y - r * 0.55)}")
    app.wait_text(re.compile(r"^angle 8\d$"))
    app.cmd(f"touch up {int(x - r * 0.6)} {int(y - r * 0.55)}")


def dates(app):
    page(app, "Dates")
    t = texts(app)
    app.expect(t[:6] == ["Jan", "Feb", "Mar", "Apr", "May", "Jun"], f"{t[:6]}")
    app.expect({"January", "February", "June"} <= set(t), f"{t}")
    m = marks(app)
    bars_ = [r[2] for r in m[6:12]]
    for r, name in zip(bars_, ("January", "February", "March", "April", "May", "June")):
        n = label(app, name, r[3])
        app.expect(abs((n[0] + n[2]) - (r[0] + r[2])) <= 4, f"{name} is under its bar: {n} {r}")
    app.expect(len([x for x in t if x.endswith("AM") or x.endswith("PM")]) >= 3, f"the hours: {t}")


def axes(app):
    page(app, "Axes")
    t = texts(app)
    app.expect(["0 pc #0 of 3", "6 pc #1 of 3", "12 pc #2 of 3"] == [x for x in t if "pc" in x], f"{t}")
    zero, six = app.find("0 pc #0 of 3").rect, app.find("6 pc #1 of 3").rect
    look, bar = Look(app), marks(app)[0][2]
    app.expect(zero[2] < bar[0], "the labels are on the left")
    look.expect(bar[0] - 10, (six[1] + six[3]) / 2, RED, "a line of the app's color")
    green = label(app, "North")
    app.expect(any(near(look.at(x, y), GREEN, 20) for x in range(green[0], green[2]) for y in range(green[1], green[3])), "a label of the app's color")
    app.expect({"0%", "50%", "100%"} <= set(t), f"the format: {t}")
    app.expect(label(app, "4")[3] < label(app, "100%")[3], "an axis on top")


def titles(app):
    page(app, "Titles")
    m, look = marks(app), Look(app)
    for r, c in zip(m, (RED, GREEN, (0, 0, 0))):
        look.middle(r[2], c, f"the color said for {r[0]}")
    here, sold = app.find("Shops here").rect, app.find("Pieces sold").rect
    app.expect(here[1] > m[0][2][3] and sold[3] < m[1][2][1], "a title below and one on top")
    legend = [n for n in app.nodes() if n.text == "West" and n.role == "StaticText"][0]
    app.expect(any(n.rect[3] <= sold[1] and n.text == "West" for n in app.nodes()), f"the legend is on top: {legend}")
    turned = app.find("Turned").rect
    app.expect(turned[3] - turned[1] > turned[2] - turned[0], f"a title on the left is turned: {turned}")
    app.wait_text("My own legend")
    look.middle(m[5][2], (175, 82, 222), "two colors for three values: the first again")
    r = m[6][2]
    app.expect(near(look.at(r[0] - 4, r[1] + 5), (255, 170, 187), 20), f"the plot's background: {look.at(r[0] - 4, r[1] + 5)}")


def scales(app):
    page(app, "Scales")
    m = marks(app)
    x = lambda i: (m[i][2][0] + m[i][2][2]) / 2
    app.expect(x(0) < 200 and x(4) > x(0), f"without zero it begins at the first: {x(0)}")
    app.expect(x(5) > x(9), "reversed")
    steps = [x(i + 1) - x(i) for i in range(10, 13)]
    app.expect(max(steps) - min(steps) <= 1, f"a logarithmic scale: {steps}")
    app.expect(near((x(14),), (93 + 100 + 20 / 200 * 400,), 4), f"the space at the ends: {x(14)}")
    names = [n for n in app.nodes() if n.text in ("West", "South", "North", "Other") and n.role == "StaticText"]
    app.expect([n.text for n in sorted(names, key=lambda n: n.rect[0])] == ["West", "South", "North", "Other"], "a domain changed by the app")
    r = [(m[i][2][0] + m[i][2][2]) / 2 for i in range(len(m) - 4, len(m))]
    app.expect(max(r[i + 1] - r[i] for i in range(3)) - min(r[i + 1] - r[i] for i in range(3)) <= 2, f"square roots: {r}")
    app.expect(m[-1][2][1] > m[-4][2][1], "turned over")


def notes(app):
    page(app, "Notes")
    m = marks(app)
    for r, name in zip(m, ("n5", "n9", "n7")):
        n = app.find(name).rect
        app.expect(abs(n[0] + n[2] - r[2][0] - r[2][2]) <= 4 and 0 <= r[2][1] - n[3] <= 8, f"{name} stands on its bar: {n} {r}")
    app.expect(app.find(f"w{(m[0][2][2] - m[0][2][0]) // 2}"), "an annotation knows how wide its mark is")
    n = app.find("the last of the hours").rect
    app.expect(n[2] <= 693 and n[2] > 660, f"moved into the chart: {n}")


def effects(app):
    page(app, "Effects")
    m, look = marks(app), Look(app)
    top = [look.at((r[2][0] + r[2][2]) / 2, r[2][1] + 6) for r in m[:3]]
    app.expect(top[1][0] > top[2][0] > top[0][0], f"one gradient for the whole plot: {top}")
    r = m[4][2]
    app.expect(near(look.at(r[0] + 3, r[1] + 3), (255, 255, 255), 90), "cut to a capsule")
    app.expect(sum(look.at(r[2] + 6, (r[1] + r[3]) / 2)) < 700, "with a shadow")
    a, b = m[-2][2], m[-1][2]
    app.expect(b[0] - a[2] < 10, f"moved by 40: {a} {b}")


def proxy(app):
    page(app, "Proxy")
    app.expect(app.find(re.compile(r"^bg NorthSouthWest (\d+) \1$")), f"domain, range and size: {texts(app)}")
    first = marks(app)[3][2]
    x, y = (first[0] + first[2]) / 2, (first[1] + first[3]) / 2
    look = Look(app)
    app.expect(any(near(look.at(x + d, y), GREEN, 60) for d in range(16, 24)), "the ring is around the value")
    app.tap(x + 8, y)
    app.wait_text("at 3 8 domain [0, 6] [0.0, 10.0] true")


def selection(app):
    page(app, "Selection")
    m = marks(app)
    south, west = m[1][2], m[2][2]
    app.cmd(f"touch down {(south[0] + south[2]) // 2} {south[3] - 20}")
    app.wait_for("South", lambda: any("selected South" in l for l in app.log))
    app.settle()
    look = Look(app)
    look.middle(south, BLUE, "what is selected")
    app.expect(near(look.at((west[0] + west[2]) / 2, west[3] - 20), (178, 215, 255), 12), "the others are pale")
    app.cmd(f"touch move {(west[0] + west[2]) // 2} {west[3] - 20}")
    app.wait_for("West", lambda: any("selected West" in l for l in app.log))
    app.cmd(f"touch up {(west[0] + west[2]) // 2} {west[3] - 20}")
    app.wait_for("nil", lambda: any("selected nil" in l for l in app.log))
    line = [r[2] for r in m[3:]]
    x = lambda i: (line[i][0] + line[i][2]) // 2
    y = line[2][1]
    app.cmd(f"drag {x(1)} {y} {x(4)} {y}")
    app.settle()
    app.wait_text("from 1 to 4")
    app.shot("Selection-range")
    app.tap(x(5), y)
    app.wait_text("no range")


def scrolling(app):
    page(app, "Scrolling")
    ys = [r for r in marks(app) if "row 1" in r[0] + r[1]]
    app.expect(ys and ys[0][0] == "row 10", f"begins where it was told: {[r[0] for r in marks(app)][-6:]}")
    y = 460
    app.cmd(f"swipe 560 {y} 260 {y} 120")
    app.settle()
    n = app.wait_text(re.compile(r"^x is [1-9]\d*$"))
    at = int(n.text.split()[-1])
    app.expect(at % 5 == 0, f"rests at a multiple of 5: {at}")
    app.expect(str(at + 5) in texts(app, (500, 560)), f"the axis came along: {texts(app, (500, 560))}")
    app.shot("Scrolling-moved")
    line = label(app, str(at), 500)[0] - 8  # 4 points after its line, which is where the plot begins
    app.expect(abs(line - 93) <= 3, f"the value is at the edge: {line}")
    app.tap_text("Go to 40")
    app.wait_text("x is 40")
    app.expect("45" in texts(app, (500, 560)), f"scrolled by the app: {texts(app, (500, 560))}")


def changing(app):
    page(app, "Changing")
    a, b = (r[2] for r in marks(app))
    x, full = (a[0] + a[2]) / 2, a[3] - (a[3] - a[1]) * 5
    app.cmd("tap-text Grow")
    seen, end = set(), time.time() + 30
    while time.time() < end:
        look = Look(app)
        y = a[3] - 2
        while near(look.at(x, y), RED):
            y -= 1
        seen.add(y)
        if y <= full + 2:
            break
    app.expect(any(full + 20 < y < a[1] - 20 for y in seen), f"it grows, and does not jump: {sorted(seen)}")
    app.settle()
    app.tap_text("Remove")
    app.expect([r[0] for r in marks(app)] == ["A"], f"one is left: {marks(app)}")
    look = Look(app)
    look.middle(b, (255, 255, 255), "the other is gone")


def turned(app):
    page(app, "Turned")
    m, t = marks(app), texts(app)
    app.expect(m[0][2][0] > m[6][2][0], "the first value is on the right")
    app.expect("7.500" in t and "janv." in t and "févr." in t, f"numbers and dates of the language: {t}")
    app.expect(app.find("7.500").rect[2] < m[6][2][0] + 4, "the axis is on the left")
    bars_ = m[14:17]
    app.expect(len({r[2][2] for r in bars_}) == 1 and label(app, "North")[0] > bars_[0][2][2], "the bars begin on the right")


def spoken(app):
    page(app, "Spoken")
    m = marks(app)
    app.expect([r[:2] for r in m] == [("North", "Sold: 5"), ("The south", "9 pieces")], f"{m}")
    app.expect(any(n.id == "south" for n in app.nodes()), "the identifier")


def plots(app):
    page(app, "Plots")
    m, look = marks(app), Look(app)
    app.expect(len(m) == 40 + 40 + 3 + 14 + 14, f"{len(m)} marks")
    app.expect(m[39][2][2] - m[39][2][0] > 1.8 * (m[0][2][2] - m[0][2][0]), "the size of each")
    app.expect({"even", "odd", "Hill", "Lake"} <= set(texts(app)), "the legends")
    r = m[40 + 20][2]
    look.expect((r[0] + r[2]) / 2, r[1] + 4, RED if 20 % 2 == 0 else GREEN, "the color of each")
    wide = sum(near(look.at(x, r[3] - 4), RED, 60) for x in range(r[0] - 6, r[2] + 6))
    app.expect(7 <= wide <= 9, f"4 points wide: {wide} pixels")


def functions(app):
    page(app, "Functions")
    look = Look(app)
    line = lambda x, y, by=4: any(near(look.at(x + d, y + e), BLUE, 60) for d in range(-by, by + 1) for e in range(-by, by + 1))
    # Three plots, whose corners are at the labels of the y axis: a label is 4 points beside the plot, and 4 points after its line below it.
    high = lambda text, below=0: sum(label(app, text, below)[1::2]) / 2
    wide = lambda text, below: label(app, text, below)[0] - 8
    top, zero = high("1"), high("0")
    x0, x2 = wide("0", zero + 60), wide("2", zero + 60)
    app.expect(line(x0 + (x2 - x0) * 0.7854, top), "the top of the wave is at the half of pi")
    app.expect(line(x0 + (x2 - x0) * 1.5708, zero), "and it is zero at pi")
    low = high("5", zero)
    half = high("0", low)
    x0 = wide("0", half + 60)
    x2 = wide("2", half + 60)
    app.expect(line(x0 + (x2 - x0) / 2, half - (half - low) / 5), "1 / x at 1")
    app.expect(not any(line(x0, y, 1) for y in range(int(low) + 4, int(half) - 4)), "no line at 0, where it is not defined")
    up, middle = high("1.0"), high("0", high("1.0"))
    right = label(app, "1.0")[0] - 8
    r = middle - up
    x = wide("0", middle + r - 4)
    ends = [n.rect for n in app.nodes() if n.role == "StaticText" and n.text == "-1.0" and n.rect[1] > zero + 300]
    left, below = min(r[0] for r in ends) - 8, min(r[1] + r[3] for r in ends) / 2
    app.expect(abs(x - (left + right) / 2) < 3 and abs(middle - (up + below) / 2) < 3, f"zero is in the middle: {left} {x} {right}, {up} {middle} {below}")
    for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1), (0.7071, 0.7071), (-0.7071, 0.7071), (0.7071, -0.7071), (-0.7071, -0.7071)):
        app.expect(line(x + (right - x) * a, middle - r * b), f"the circle at {a}, {b}")
    app.expect(not line(x, middle), "and nothing in its middle")


def own(app):
    page(app, "Own")
    m = marks(app)
    app.expect(m[0][:2] == ("Good", "Weight: 30"), f"a type of the app: {m[0]}")
    bad = next(r for r in m if r[0] == "Bad")[2]
    x, y = (bad[0] + bad[2]) // 2, bad[3] - 30
    app.cmd(f"touch down {x} {y}")
    app.wait_for("the mood", lambda: any("mood Bad" in l for l in app.log))
    app.cmd(f"touch up {x} {y}")
    app.settle()


def bins(app):
    page(app, "Bins")
    app.wait_text("bins [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100]")
    app.wait_text("months [1, 2, 3, 4, 5] 1")
    app.wait_text("whole [0, 25, 50, 75, 100] 3 1")
    m = sorted(r[2] for r in marks(app))
    app.expect(len(m) == 10 and all(0 <= b[0] - a[2] <= 4 for a, b in zip(m, m[1:])), f"side by side: {m}")


def across(m):
    return [(r[2][0] + r[2][2]) / 2 for r in m]


def even(app, x, what):
    steps = [b - a for a, b in zip(x, x[1:])]
    app.expect(steps and min(steps) > 10 and max(steps) - min(steps) <= 2, f"{what}: {x}")


def logzero(app):
    """Logarithmic scales without a value above zero, or told to begin at zero or less, are there with their lines."""
    page(app, "LogZero")
    m, t = marks(app), texts(app)
    app.expect(t[:5] == ["a", "1", "2", "5", "10"], f"with no value from 1 to 10: {t[:5]}")
    for n, what in ((0, "from 0"), (3, "from -10")):
        app.expect([r[0] for r in m[n:n + 3]] == ["20", "200", "700"], f"{m}")
        x = across(m)[n:n + 3]
        app.expect(abs((x[1] - x[0]) / 300 - 1) < 0.02 and abs(x[0] - 93 - 90.3) < 4, f"{what}: a tenfold is half of the plot from 10 to 1000: {x}")
    app.expect([x for x in t if x == "1,000"] == ["1,000"] * 2, f"{t}")
    small, big = (r[2][2] - r[2][0] for r in m[-2:])
    app.expect(big > 2 * small, f"a size on such a scale: {small} {big}")
    app.expect("Charts: a logarithmic scale from zero or less" in app.gaps(), "it says so")


def bent(app):
    page(app, "Bent")
    x = across(marks(app))
    for n, what in ((slice(0, 4), "the third root of cubes"), (slice(4, 9), "a symmetric logarithm"), (slice(9, 12), "one with a slope of ten"), (slice(12, 15), "roots on both sides of zero")):
        even(app, x[n], what)
    app.expect(abs(x[0] - 93) <= 1 and abs(x[3] - 693) <= 1, f"from end to end: {x[:4]}")
    app.expect(abs(label(app, "-2")[0] - 8 - (x[13] - (x[13] - x[12]) * 0.7071)) <= 3, "a line stands at its root")


def thirds(app):
    page(app, "Thirds")
    t = texts(app)
    app.expect({"s0.0", "s0.3", "s0.6", "s0.9"} <= set(t), f"steps of 0.3: {t}")
    app.expect({"t0.0", "t1.1", "t2.2", "t3.3"} <= set(t), f"steps of 1.1: {t}")
    app.expect("ends [0.0, 0.3]" in t, f"the end of the scale: {t}")


def clock(app):
    page(app, "Clock")
    t = texts(app)
    app.expect([x for x in t if x[0] == "h"] == ["h7.0", "h7.12", "h8.0", "h8.12", "h9.0", "h9.12", "h10.0"], f"midnight and noon: {t}")
    app.wait_text("spring 8/0 8/6 8/12 8/18 9/0 9/6")
    app.wait_text("autumn 1/0 1/2 1/4 1/6")
    app.wait_text("one by one 1/0 1/1 1/1 1/2 1/3")
    app.wait_text("fives 1/0 1/5 1/10 1/15 1/20 2/1 2/6")


def whole(app):
    """The first and the last value of what the bins were made for are in the first and the last bin."""
    page(app, "Whole")
    want = ["a [0, 3, 6, 10] 3 good", "b [0, 1, 2, 3, 4, 5] good", "c [0, 25, 50, 75, 100, 125, 150, 175, 200, 225, 250, 255] good", "d [-128, -100, -50, 0, 50, 100, 127] good",
            "e [-128, -1, 127] good", "f [0, 100, 200, 255] good", "g good 3", "h good true", "k 8,765 good", "m 0 true", "n true"]
    app.expect(texts(app) == want, f"{texts(app)}")


def long(app):
    page(app, "Long")
    t = texts(app, (0, 480))
    app.expect({"0 #0", "10 #1", "20 #2", "30 #3", "40 #4"} <= set(t), f"the axis of what is seen: {t}")
    app.expect({"5.7.0", "5.7.15", "5.7.30", "5.7.45"} <= set(texts(app)), f"quarters of an hour among eight months of them: {texts(app)}")
    app.expect(any(r[0] == "r200" for r in marks(app)), "a row in the middle")
    wide = label(app, "r200")
    app.expect(wide[0] > 210, f"there is room for the longest name: {wide}")
    look = Look(app)
    a, b = next(r for r in marks(app) if r[0] == "0" and r[2][1] > 600)[2], next(r for r in marks(app) if r[0] == "30,000")[2]
    lines_ = max(sum(sum(look.at(x, y)) < 755 for x in range(a[2] + 10, b[0] - 10)) for y in range(a[3], a[3] + 40, 2))  # they are dashed
    app.expect(lines_ > 100, f"many lines where the app asks for 30,000: {lines_}")
    app.tap_text("Far")
    app.wait_text("x is 60,000")
    app.settle()
    t = texts(app, (0, 480))
    app.expect({"60,000 #6,000", "60,020 #6,002"} <= set(t), f"and of another part: {t}")
    app.shot("Long-far")
    app.tap_text("Asked")
    asked = lambda: [int(l.split()[-2]) for l in app.log if "asked for" in l]
    app.wait_for("the number", asked)
    app.expect(asked()[-1] < 2000, f"only what is near is made: {asked()} of 10,001")


def heavy(app):
    """The work grows as the number of marks does: four times as many do not take twice as long each. How fast the machine is says nothing, so
    the time alone is only a stop. A machine that is busy with something else for a moment gets another try."""
    page(app, "Heavy")
    took = lambda: [(int(m[2] or 36000), int(m[3])) for m in (re.search(r"an area try (\d+)(?: of (\d+) marks)? took (\d+) ms", l) for l in app.log) if m]

    def tap(name):
        n = len(took()) + 1
        app.tap_text(name)
        app.wait_for(f"try {n}", lambda: len(took()) >= n, 60)

    if not app.find("Fewer"):  # a package from before there were two sizes
        tap("Again")
        tap("Again")
        print(f"36,000 marks were worked out in {[t for _, t in took()]} ms")
        app.expect(min(t for _, t in took()) < 15000 * SLOW, f"36,000 marks took {took()} ms")
        return
    for attempt in range(4):
        start = len(took())
        for name in ("Fewer", "Fewer", "Again", "Again"):  # the first of each is also the change from the other size
            tap(name)
        few, many = (min(t / n for n, t in took()[start:] if n == size) for size in (9000, 36000))
        print(f"a mark took {few * 1000:.0f} us of 9,000 and {many * 1000:.0f} us of 36,000")
        app.expect(many * 36000 < 15000 * SLOW, f"36,000 marks took {many * 36000:.0f} ms")
        if many < 2 * few:
            return
    app.expect(False, f"a mark of 36,000 takes {many / few:.1f} times as long as one of 9,000")


def nonumbers(app):
    """What is no number is left out, and what it is stacked with is not."""
    page(app, "NoNumbers")
    m = marks(app)
    look = Look(app)
    for n, how in enumerate(("standard", "normalized", "center")):
        red, green = m[2 * n][2], m[2 * n + 1][2]
        app.expect(green[3] == red[1] and abs((green[3] - green[1]) - (red[3] - red[1])) <= 1 and red[3] - red[1] > 60, f"{how}: {red} {green}")
        look.middle(red, RED, how)
        look.middle(green, GREEN, how)
    app.expect(len(m) == 6 + 3 * 8 + 2, f"{len(m)} marks")
    for n, how in enumerate(("standard", "normalized", "center")):
        part = m[6 + 8 * n:][:8]
        low, high = next(r for r in part if "low" in r[1] and r[0] == "3")[2], next(r for r in part if "high" in r[1] and r[0] == "3")[2]
        app.expect(high[3] == low[1], f"{how}, areas: {low} {high}")
        look.expect((low[0] + low[2]) / 2, (low[1] + low[3]) / 2, RED, how + ", the low area")
        look.expect((low[0] + low[2]) / 2, (high[1] + high[3]) / 2, GREEN, how + ", the high one")
    a, b = m[-2][2], m[-1][2]
    look.middle(a, RED, "half of the round")
    look.middle(b, GREEN, "the other half")
    app.expect(b[2] == a[0] and a[3] - a[1] == 240, f"{a} {b}")


def gesture(app):
    """The proxy that a gesture gets knows where the plot is."""
    page(app, "Touches")
    m = marks(app)
    x, y = (m[2][2][0] + m[2][2][2]) // 2, (m[2][2][1] + m[2][2][3]) // 2
    app.cmd(f"touch down {x} {y}")
    app.cmd(f"touch move {x + 100} {y}")
    app.wait_text(re.compile(r"^dragged 3 true 0 \d+$"))
    app.cmd(f"touch up {x + 100} {y}")
    bar = next(r for r in m if r[0] == "25")[2]
    app.tap((bar[0] + bar[2]) // 2 + 2, bar[3] - 10)
    # The plot begins 20 hours before what is seen, each of 300 / 12 points or a little less.
    n = app.wait_text(re.compile(r"^tapped 25 -4\d\d 0$"))
    app.expect(abs(int(n.text.split()[2]) + 20 * (m[8][2][0] + m[8][2][2] - m[7][2][0] - m[7][2][2]) / 4) < 60, f"{n.text}")


def selectiony(app):
    page(app, "SelectionY")
    m = marks(app)
    logged = lambda text: app.wait_for(text, lambda: any(text in l for l in app.log))
    x, eight, three = 400, sum(m[3][2][1::2]) // 2, sum(m[2][2][1::2]) // 2
    app.cmd(f"touch down {x} {eight}")
    logged("height 8")
    app.cmd(f"touch move {x} {three}")
    logged("height 3")
    app.cmd(f"touch up {x} {three}")
    logged("height nil")
    for r in m[7:10]:
        app.cmd(f"touch down {r[2][0] + 20} {sum(r[2][1::2]) // 2}")
        logged("row " + r[0])
        app.cmd(f"touch up {r[2][0] + 20} {sum(r[2][1::2]) // 2}")
    logged("row nil")
    last = [r[2] for r in m[10:]]
    app.cmd(f"drag {x} {sum(last[2][1::2]) // 2} {x + 40} {sum(last[3][1::2]) // 2}")
    app.wait_text("from 3 to 8")
    app.tap(x, sum(last[4][1::2]) // 2)
    app.wait_text("no heights")


def days(app):
    """A scroll comes to rest at midnight, and a long one at the first of a month."""
    page(app, "Days")
    app.wait_text("day 3-4 0:0")
    m = marks(app)
    step, y = m[1][2][0] - m[0][2][0], m[0][2][3] - 10
    app.expect(m[0][0] == "Mar 4", f"{m[0]}")
    app.cmd(f"drag 500 {y} {int(500 - 2.3 * step)} {y} 600")
    app.settle()
    n = app.wait_text(re.compile(r"^day 3-([6-9]|1\d) \d+:\d+$"))
    app.expect(n.text.endswith(" 0:0"), f"at midnight: {n.text}")
    first = marks(app)[0]
    app.expect(first[0] == "Mar " + n.text.split()[1].split("-")[1] and abs(first[2][0] - m[0][2][0]) <= 2, f"the day is at the edge: {first}, {n.text}")
    y = 860
    for month in (2, 3):  # 20 days are seen, and a scroll goes no farther than that
        app.cmd(f"swipe 600 {y} 100 {y} 100")
        app.settle()
        app.wait_text(f"month {month}-1 0:0")


def looks(app):
    page(app, "Looks")
    m, look = marks(app), Look(app)
    size = [r[2][2] - r[2][0] for r in m]
    def corner(r, d=3):
        return look.at(r[2][0] + d, r[2][1] + d)
    white = (255, 255, 255)
    # A square fills its corner; one with a side of a circle's area is smaller than the circle, and a diamond is larger.
    for part, order in ((m[:3], "square circle diamond"), (m[3:6], "diamond circle square")):
        for r, name in zip(part, order.split()):
            app.expect(near(corner(r), BLUE) == (name == "square"), f"{r[0]} is a {name}: {corner(r)}")
        wide = dict(zip(order.split(), (r[2][2] - r[2][0] for r in part)))
        app.expect(wide["square"] < wide["circle"] < wide["diamond"], f"{wide}")
    app.expect([t for t in texts(app) if t in ("one", "two", "three")][6:12] != [], "legends")
    def thick(r, x):
        y = (r[2][1] + r[2][3]) / 2
        return sum(near(look.at(x, y + d), BLUE, 60) for d in range(-14, 15))
    one, two, three = (m[n] for n in (6, 8, 10))
    app.expect(3 <= thick(one, 300) <= 5 and 15 <= thick(two, 300) <= 17, f"thin and thick: {thick(one, 300)} {thick(two, 300)}")
    dash = [thick(three, x) > 4 for x in range(120, 640)]
    app.expect(0.4 < sum(dash) / len(dash) < 0.6, f"half of a dashed line is not there: {sum(dash)} of {len(dash)}")
    # From 100 to 900: the middle is 500; the sides are as the roots.
    for part, areas_ in ((size[12:15], (100, 500, 900)), (size[15:18], (900, 400, 100))):
        for got, area in zip(part, areas_):
            app.expect(abs(got - 4 * (area / 3.14159) ** 0.5) <= 2, f"an area of {area}: {part}")
    del white


def moreplots(app):
    page(app, "MorePlots")
    m, look = marks(app), Look(app)
    for r, c in zip(m, (RED, BLUE, BLUE, GREEN)):
        app.expect((r[2][2] - r[2][0], r[2][3] - r[2][1]) == (80, 60), f"40 by 30 points: {r}")
        look.expect(r[2][0] + 15, r[2][1] + 30, c, "a rectangle of " + r[0])
    box = m[4][2]
    look.middle(box, ORANGE, "a rectangle from value to value")
    two = label(app, "2", box[3])[0] - 8 if "2" in texts(app, (box[3], 760)) else 2 * box[2] - box[0]
    app.expect(abs((two - box[0]) / (box[2] - box[0]) - 2) < 0.03, f"half of the plot: {box} {two}")
    for n, colors, hole in ((5, (RED, GREEN, ORANGE), False), (8, (BLUE, GREEN, ORANGE), True)):
        r, q, last = (m[n + k][2] for k in range(3))
        x, y, wide = (r[0] + q[2]) / 2, (r[1] + r[3]) / 2, r[2] - r[0]
        for at, c in zip(((0.7, 0), (-0.5, 0.5), (-0.5, -0.5)), colors):
            look.expect(x + at[0] * wide, y + at[1] * wide, c, "a sector")
        look.expect(x + 6, y + 10, (255, 255, 255) if hole else colors[0], "the middle")
    app.expect(near(look.at(sum((m[8][2][0], m[9][2][2])) / 2, m[8][2][1] + 30), (255, 255, 255), 40), "a gap between two sectors")
    app.expect([t for t in texts(app) if t in ("half", "quarter", "last")] == ["half", "quarter", "last"], "a legend")


def room(app):
    """With padScale the scale takes less of the plot, and an annotation is beside its mark, in the plot."""
    page(app, "Room")
    m = marks(app)
    tall, plain, lying_ = m[:3], m[3:6], m[6:]
    top = plain[1][2][1]  # the bar of 9 in a scale that ends at 9
    height = lambda r: r[2][3] - r[2][1]
    for r, name in zip(tall, ("tall 5", "tall 9", "tall 7")):
        n = app.find(name).rect
        app.expect(abs(r[2][1] - (n[1] + n[3]) / 2 - 48) <= 3 and n[1] - 20 >= tall[0][2][3] - height(plain[1]) - 1, f"{name} stands on its bar: {n} {r}")
    app.expect(80 <= height(plain[1]) - height(tall[1]) <= 96, f"room for 44 points: {height(plain[1])} {height(tall[1])}, {top}")
    app.expect(abs(height(tall[0]) / height(tall[1]) - 5 / 9) < 0.02 and tall[0][2][3] == tall[1][2][3], "the bars are still as high as their numbers")
    for r, name in zip(lying_, ("a wide one 5", "a wide one 9", "a wide one 7")):
        n = app.find(name).rect
        app.expect(4 <= n[0] - r[2][2] <= 12 and n[2] <= 694, f"{name} is beside its bar: {n} {r}")


def odd(app):
    """Nothing to show, one value, numbers that are none: no crash, and the chart beside it is drawn."""
    page(app, "Odd")
    m = marks(app)
    app.expect(any(r[0] == "category 29" for r in m), f"the last chart is there: {m[-1:]}")
    t = texts(app)
    app.expect(not any("nan" in x.lower() or "inf" in x.lower() for x in t), f"{t}")


def styles(app):
    page(app, "Styles")
    m, look = marks(app), Look(app)
    app.expect(len(m) == 3, f"the marks: {m}")
    dot = m[0][2]
    look.middle(dot, BLUE, "a circle as the symbol")
    look.expect(dot[0] + 2, dot[1] + 2, (255, 255, 255), "beside the circle, in its square")
    for r in m[1:3]:
        c = look.at((r[2][0] + r[2][2]) / 2, (r[2][1] + r[2][3]) / 2)
        app.expect(c[0] > 200 and c[0] > c[1] + 60 and c[0] > c[2] + 60, f"a red of the gradient: {c}")
    app.wait_text("bins ab cdef true")


def many(app):
    page(app, "Many")
    start = time.time()
    app.tap_text("Shift")
    app.wait_text("phase 1.000000")
    print(f"3400 marks moved in {time.time() - start:.1f} s")


def dark(app):
    app.cmd("appearance dark")
    for name in ("Stacks", "Lines", "Sectors", "Points", "Heat"):
        app.cmd("open checkcharts://" + name)
        app.settle()
        app.wait_text("page " + name)
        app.shot(name + "-dark")
        if name == "Stacks":
            look, m = Look(app), marks(app)
            look.middle(m[0][2], DARK["blue"], "the first color in the dark")
            look.middle(m[2][2], DARK["green"], "the second")
            look.expect(4, 1600, (0, 0, 0), "the ground")
    app.cmd("appearance light")


def check(app):
    for part in (bars, lying, stacks, lines, curves, areas, points, rules, heat, sectors, dates, axes, titles, scales, notes, effects, proxy, selection, scrolling,
                 changing, turned, spoken, plots, functions, own, bins, odd, many, logzero, bent, thirds, clock, styles, whole, long, heavy,
                 nonumbers, gesture, selectiony, days, looks, moreplots, room, dark):
        part(app)
    page(app, "Gaps")
    app.expect(app.gaps() == GAPS, f"{app.gaps()}")
