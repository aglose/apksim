"""What goes wrong between two things that work alone: each page is opened by its name."""
import re
import time

GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def page(app, name):
    app.cmd("open checkuibetween://" + name)
    app.settle()


def delegates(app):
    page(app, "Delegates")
    app.wait_text("app 0 view 0 scene active")
    app.tap_text("Token")
    app.wait_text("app 1 view 1 scene active")
    app.tap_text("Scene")
    app.wait_text("app 1 view 1 scene touched")


def chores(app):
    page(app, "Chores")
    app.wait_text("own wash false")
    app.wait_text("kit wash false")
    app.tap_text("Finish")
    app.wait_text("own wash true")
    app.wait_text("kit wash true")
    app.tap_text("Name it")
    app.wait_text("own dry true")
    app.wait_text("kit dry true")


def drawings(app):
    page(app, "Drawings")
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def look(rows):
        app.settle()
        for name, (first, last) in rows.items():
            a, b, c, d = app.find(name).rect
            got = [app.pixel(a + (110 + x) * scale, (b + d) / 2)[1] < 120 for x in (10, 70)]
            app.expect(got == [first, last], f"red at the left and the right of {name}: {got}")

    look({"canvas": (True, False), "shape": (True, False), "clip": (True, False), "slid": (True, False), "visual": (True, False)})
    app.tap_text("Fill up")
    look({"canvas": (True, True), "shape": (True, True), "clip": (True, True), "visual": (False, True)})
    a, b, c, d = app.find("slid").rect
    app.expect(app.pixel(a + 165 * scale, (b + d) / 2)[1] < 120, "the effect moved it by 20")
    a, b, c, d = app.find("ring").rect
    middle = a + 150 * scale, (b + d) / 2
    app.expect(app.pixel(*middle)[1] < 120, "the ring is full")
    app.tap_text("Hollow")
    app.expect(app.pixel(*middle)[1] > 240, "the ring is hollow")
    app.tap_text("Hollow")
    app.expect(app.pixel(*middle)[1] < 120, "the ring is full again")


def numbers(app):
    page(app, "Numbers")
    app.tap_text("1")
    app.cmd("key DEL")
    app.type("42")
    app.wait_text("n 1 saved none")
    app.cmd("key ENTER")
    app.wait_text("n 42 saved commit 42 submit 42")


def barred(app):
    page(app, "Barred")
    app.tap_text("Kit field")
    app.wait_text("Formats")
    app.tap_text("With keys")
    app.tap_text("Our field")
    app.wait_text("Ours")
    app.no_text("Formats")
    app.tap_text("Kit field")
    app.wait_text("Formats")


def row_sheet(app):
    page(app, "RowSheet")
    app.tap_text("Open one")
    app.tap_text("Delete one")
    app.wait_text("Deleted")
    app.tap_text("Good")
    app.no_text("Open one")
    app.tap_text("Open two")
    app.wait_text("Delete two")
    app.tap_text("Delete two")
    app.tap_text("Good")


def shared(app):
    page(app, "Shared")
    app.tap_text("Share it")
    app.wait_text("shared words")
    time.sleep(2)
    app.tap_text("Close")
    app.wait_text("While it was shared")
    app.tap_text("Good")


def kept(app):
    page(app, "Kept")
    for i in range(3):
        app.tap_text("Open")
        app.wait_text("low thing")
        app.tap_text("Close")
        app.no_text("low thing")
    app.wait_for("the objects of the closed sheets to end", lambda: len([s for s in app.log if s.strip() == "a thing ended"]) >= 3)


def swiped(app):
    page(app, "Swiped")
    count = lambda: len([s for s in app.log if s.strip() == "first appears"])
    app.wait_for("the first page", lambda: count() == 1)
    app.tap_text("Further")
    app.wait_text("the detail")
    w, h = app.pixels()[:2]
    app.cmd(f"touch down 4 {h // 2}")
    for x in (40, 80, 120, 80, 40, 10):
        app.cmd(f"touch move {x} {h // 2}")
        time.sleep(0.1)
    app.cmd(f"touch up 10 {h // 2}")
    app.settle()
    app.wait_text("the detail")
    app.expect(not app.find("Further"), "the swipe was let go")
    n = count()
    app.cmd("back")
    app.settle()
    app.wait_text("Further")
    app.wait_for("the first page to appear again", lambda: count() == n + 1)


def heads(app):
    page(app, "Heads")

    def look(name):
        app.settle()
        a, b, c, d = app.wait_text(name).rect
        return a, d - b, app.pixel(a - 6, (b + d) / 2)

    app.tap_text("Again 0")
    app.wait_text("new 0")
    app.tap_text("Again 1")
    app.no_text("new 0")
    one, two = look("Head one"), look("Head two")
    app.expect(one == two, f"a header without rows is one all the same: {one}, {two}")


def converted(app):
    page(app, "Converted")
    a, b, c, d = app.wait_text("target").rect
    app.tap((a + c) // 2, (b + d) // 2)
    app.wait_text(re.compile(r"^tapped at (99|100|101) (49|50|51)$"))


def tabs(app):
    page(app, "Tabs")
    for tab, text in (("No", "has no more"), ("Own", "own label"), ("First", "More tabs")):
        app.tap_text(tab)
        app.wait_text(text)
    app.tap_text("More tabs")
    for tab, text in (("Extra", "the extra one"), ("Yes", "has more")):
        app.tap_text(tab)
        app.wait_text(text)
    app.no_text("No")
    page(app, "ChosenTabs")
    app.wait_text("page b")
    app.tap_text("page b")
    app.wait_text("each page 2")
    app.tap_text("Aa")
    app.wait_text("page a")


def wrapped(app):
    """Below the bar, wherever the scroll view is, and on under it when it is moved."""
    page(app, "Wrapped")
    first = None
    for kind in range(9):
        app.wait_text(f"Kind {kind}")
        app.settle()
        row, bar = app.find("row 0"), app.find(f"Kind {kind}")
        app.expect(row and row.rect[1] >= bar.rect[3], f"kind {kind}: the first row is below the bar: {row and row.rect}, {bar.rect}")
        if kind == 0:
            first = row.rect[1]
        elif kind < 8:
            app.expect(row.rect[1] == first, f"kind {kind}: the first row is where it is in the plain one, at {first}: {row.rect[1]}")
        w, h = app.pixels()[:2]
        last = app.find("row 12").rect
        app.cmd(f"drag {w // 2} {last[1]} {w // 2} {last[1] - 150} 300")
        app.settle()
        app.expect(not (n := app.find("row 0")) or n.rect[1] < row.rect[1], f"kind {kind}: it scrolls")
        app.tap_text("Another")


def frames(app):
    page(app, "Frames")
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    before = app.wait_text("box").rect[0]
    app.tap_text("Go")
    app.settle()
    app.wait_for("the box to be moved by 60", lambda: abs(app.find("box").rect[0] - before - 60 * scale) <= 2)


def typing(app):
    page(app, "Typing")
    app.tap_text("Type here")
    app.settle()
    w, h = app.pixels()[:2]
    end = app.find("at the end").rect
    app.expect(end[3] < h * 0.75, f"the page ends above the keyboard: {end}")
    # The keyboard has round corners, or lets some of the page through: what is there is the page's colour.
    r, g, b = app.pixel(w // 2, end[3] + 4)[:3]
    app.expect(r > 200 and g < 120, f"the page's background goes on below its content: {r} {g} {b}")
    app.cmd("key ENTER")
    app.settle()


def low_sheet(app):
    page(app, "LowSheet")
    app.tap_text("Open low")
    app.settle()
    top, field = app.wait_text("top of the sheet").rect, app.find("In the sheet").rect
    app.tap_text("Type")
    app.settle()
    up, above = app.find("top of the sheet").rect, app.find("In the sheet").rect
    app.expect(up[1] < top[1] - 200, f"the sheet goes up with the keyboard: {top} to {up}")
    app.expect(abs((above[1] - up[1]) - (field[1] - top[1])) < 120, f"it stays as high as it was: {field}, {above}")
    app.tap_text("Done")
    app.settle()
    app.wait_for("the sheet to come down", lambda: app.find("top of the sheet").rect == top)
    app.cmd("back")
    app.settle()


def heights(app):
    """The keyboard lifts a sheet, and changes neither how far it is dragged to close it nor which of its heights it has."""
    page(app, "Heights")
    point = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])

    def drag(points):
        a, b, c, d = app.find("top of it").rect
        x, y = (a + c) // 2, (b + d) // 2
        app.cmd(f"touch down {x} {y}")
        for i in range(1, 11):
            app.cmd(f"touch move {x} {int(y + points * point * i / 10)}")
            time.sleep(0.03)
        time.sleep(0.3)  # held, so that it is not thrown
        app.cmd(f"touch move {x} {int(y + points * point)}")
        app.cmd(f"touch up {x} {int(y + points * point)}")
        app.settle()

    for keyboard in (False, True):
        app.tap_text("Open small")
        app.wait_text("top of it")
        app.settle()
        if keyboard:
            app.tap_text("Type")
        was = app.find("top of it").rect
        drag(80)
        app.expect(app.find("top of it").rect == was, f"it comes back after a short way, keyboard {keyboard}")
        drag(150)
        app.no_text("top of it")
        app.settle()
    app.tap_text("Open tall")
    app.wait_text("is large")
    app.settle()
    app.tap_text("Type")
    drag(20)
    app.wait_text("is large")
    # With what is behind it out of reach, as it is not as low as it may be for that.
    app.tap(app.pixels()[0] // 2, 64 * point)
    app.no_text("top of it")
    app.settle()


def outline(app):
    page(app, "Outline")
    app.wait_text("root")
    app.no_text("leaf")
    app.tap_text("root")
    app.wait_text("leaf")
    app.tap_text("branch")
    app.wait_text("twig")
    app.wait_text("picked 2")
    app.tap_text("one")
    app.wait_text("picked 1")


def split_styles(app):
    page(app, "SplitStyles")
    app.wait_text("side")
    app.tap_text("Prominent")
    app.no_text("Prominent")
    app.wait_text("side")


def overflow(app):
    page(app, "Overflow")
    app.tap_text("Beside")
    app.wait_text("said beside")
    app.no_text("Hidden away")
    more = [n for n in app.nodes() if "more" in (n.text or n.desc or "").lower()]
    app.expect(more, "a button for the menu")
    app.tap_node(more[0])
    app.tap_text("Hidden away")
    app.wait_text("said hidden")
    app.tap_text("Bar")
    entry, (w, h) = app.wait_text("Of the title").rect, app.pixels()[:2]
    app.expect(w * 0.15 < entry[0] < w * 0.5, f"the menu of the title is below it: {entry}")
    app.tap_text("Of the title")
    app.wait_text("said title")


def drag_around(app):
    page(app, "DragAround")
    before, (w, h) = app.wait_text("row 0").rect[1], app.pixels()[:2]
    app.cmd(f"drag {w // 2} {h * 2 // 3} {w // 2} {h // 3} 300")
    app.settle()
    after = app.find("row 0")
    app.expect(not after or after.rect[1] < before - h // 6, f"it scrolls: {before} to {after and after.rect[1]}")
    app.expect(app.find("dragged nothing"), "the gesture around it does not take what scrolls")
    app.cmd(f"drag {w * 3 // 4} {h // 2} {w // 4} {h // 2} 300")
    app.wait_text("dragged left")


def hold_around(app):
    """A press is long enough while the finger is still down, also on a scroll view inside; a finger that moves scrolls that."""
    page(app, "HoldAround")
    w = app.pixels()[0]
    for kind, says in enumerate(("long", "held", "long", "long", "long")):
        app.wait_text(f"kind {kind}: nothing")
        x1, y1, x2, y2 = app.wait_text("tag 2").rect
        x, y = (x1 + x2) // 2, (y1 + y2) // 2
        app.cmd(f"swipe {w * 3 // 4} {y} {w // 4} {y} 200")
        app.settle()
        after = app.find("tag 2")
        app.expect(not after or after.rect[0] < x1 - w // 6, f"kind {kind} scrolls: {x1} to {after and after.rect[0]}")
        app.wait_text(f"kind {kind}: nothing")
        app.cmd(f"touch down {x} {y}")
        app.wait_text(f"kind {kind}: {says}")
        app.cmd(f"touch up {x} {y}")
        app.settle()
        app.tap_text("Next")


def row_gestures(app):
    """Rows with gestures that a scroll takes over from, whatever they are."""
    page(app, "RowGestures")
    w, h = app.pixels()[:2]
    for kind in range(10):
        before = app.wait_text(f"kind {kind}: nothing") and app.wait_text("row 0").rect[1]
        app.cmd(f"drag {w // 2} {h * 2 // 3} {w // 2} {h // 3} 300")
        app.settle()
        after = app.find("row 0")
        app.expect(not after or after.rect[1] < before - h // 6, f"kind {kind} scrolls: {before} to {after and after.rect[1]}")
        app.wait_text(f"kind {kind}: nothing")
        app.tap_text("Next")


def edge_swipe(app):
    page(app, "EdgeSwipe")
    row = app.wait_text("line 5").rect
    w, y = app.pixels()[0], (row[1] + row[3]) // 2
    app.cmd(f"drag {w // 4} {y} {w * 3 // 4} {y} 300")
    app.settle()
    app.tap_text("Do")
    app.settle()
    app.cmd(f"drag 4 {y} {w * 3 // 4} {y} 300")
    app.wait_text("the root, did 5")


def tag_menu(app):
    page(app, "TagMenu")
    app.wait_text("as list, grid")
    app.wait_text("on 18.0, false")
    for button, choice, then in (("Layout", "Grid", "as grid, grid"), ("Maybe", "A list", "as grid, list")):
        app.tap_node(next(n for n in app.nodes() if n.desc == button))
        app.tap_text(choice)
        app.wait_text(then)


def growing(app):
    page(app, "Growing")
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    names = ["top", "under one", "under two", "under three"]

    def gaps():
        app.settle()
        rects = [app.find(n).rect for n in names]
        return [round((b[1] - a[3]) / scale) for a, b in zip(rects, rects[1:])]

    want = [20, 20, 40]
    app.expect(gaps() == want, gaps())
    for i, (button, height) in enumerate((("Grow one", 70), ("Grow two", 70), ("Grow three", 90))):
        app.tap_text(button)
        want[i] = height
        app.expect(gaps() == want, f"{button}: {gaps()}, not {want}")


def check(app):
    app.wait_text("page none")
    for f in (delegates, chores, drawings, numbers, barred, row_sheet, shared, kept, swiped, heads, converted, tabs, wrapped, frames, typing,
              low_sheet, heights, outline, split_styles, overflow, drag_around, hold_around, row_gestures, edge_swipe, tag_menu, growing):
        f(app)
