"""Lists, forms, scroll views and lazy stacks of SwiftUI, a page each; the names of the pages are in App.swift."""


def check(app):
    app.wait_text("Rows")
    for name, f in [("Rows", rows), ("Thousand", thousand), ("Plain", plain), ("Pick", pick), ("Form", form), ("Scroll", scroll), ("Grids", grids),
                    ("Pinned", pinned), ("Paging", paging), ("Outline", outline), ("Search", search), ("Refresh", refresh), ("Nothing", nothing), ("Table", table), ("Written", written)]:
        open_page(app, name)
        f(app)
        app.shot(name.lower())
        app.tap_text("back")
        app.wait_text("Rows")
    app.relaunch("--locale", "ar_EG")  # from right to left a row of columns begins at its far end, which it learns while it is laid out
    for name, text in (("Scroll", "h\u0660"), ("Paging", "P\u0660"), ("Grids", "g\u0660")):  # with the digits of the language
        open_page(app, name)
        n = app.wait_text(text)
        app.settle()
        app.expect(width(app) / 2 - 40 < n.rect[0] and n.rect[2] <= width(app), f"the first of {name} is in sight: {n.rect}")
        app.tap_text("back")
        app.wait_text("Rows")


def open_page(app, name):
    if not app.find(name):
        drag(app, app.find("Pinned"), 0, -500)
    app.tap_text(name)
    app.wait_text("back")


def drag(app, node, dx, dy, ms=300):
    a, b, c, d = node.rect
    x, y = (a + c) // 2, (b + d) // 2
    app.cmd(f"drag {x} {y} {x + dx} {y + dy} {ms}")
    app.settle()


def width(app):
    return max(n.rect[2] for n in app.nodes())


def rows(app):
    for t in ["Fruits", "All of them grow on trees.", "Apple 0", "Fig 0", "Closing", "inside", "7", "coloured"]:
        app.wait_text(t)
    left, _, right, _ = app.find("All of them grow on trees.").rect
    app.expect(abs((left + right) / 2 - 393) <= 2, f"full-width footer is centered: {left}..{right}")
    app.expect(app.find("coloured").rect[0] > app.find("inside").rect[0], "the row insets")
    app.tap_text("+Pear")
    app.wait_text("Pear 1")
    app.tap_text("add")
    app.wait_text("New 4 0")
    app.wait_text("Pear 1")
    drag(app, app.find("Apple 0"), -250, 0)
    app.tap_text("Delete")
    app.no_text("Apple 0")
    app.wait_text("Pear 1")  # its state stays with it
    app.tap_text("+New 4")
    app.wait_text("New 4 1")
    app.tap_text("add")
    app.wait_text("New 5 0")
    app.wait_text("New 4 1")
    drag(app, app.find("Plum 0"), 250, 0)
    app.tap_text("Like")
    app.wait_text("liked Plum")
    app.tap_text("close it")
    app.no_text("inside")
    app.tap_text("open it")
    app.wait_text("inside")
    app.tap_text("Edit")
    app.wait_text("Done")
    handle = [n for n in app.nodes() if n.desc == "Reorder"][0]
    row = app.find("Plum 0").rect[1] - app.find("Pear 1").rect[1]
    drag(app, handle, 0, row, 900)
    app.wait_for("the moved row", lambda: [s for s in app.log if s.startswith("order Plum Pear Fig")])
    app.tap_text("Remove")
    app.tap_text("Delete")
    app.no_text("Plum 0")
    app.wait_text("Pear 1")
    app.tap_text("Done")
    app.wait_text("Edit")


def thousand(app):
    def bodies():
        n = len([s for s in app.log if s.startswith("bodies")])
        app.tap_text("count")
        return int(app.wait_for("the count", lambda: [s for s in app.log if s.startswith("bodies")][n:])[0].split()[1])

    app.wait_text("row 0 0")
    n = bodies()
    app.expect(n < 60, f"{n} rows were made for one screen of a thousand")
    app.tap_text("+row 1")
    app.wait_text("row 1 1")
    app.tap_text("change")
    app.wait_text("changed 0")
    n = bodies()
    app.expect(n < 30, f"one change made {n} rows again")
    app.tap_text("to 900")
    app.wait_text("row 900 0")
    app.expect(not app.find("row 1 1"), "the first rows are out of sight")
    n = bodies()
    app.expect(n < 80, f"{n} rows were made to go to row 900")
    app.tap_text("to 0")
    app.wait_text("row 1 1")  # with the state that it had


def plain(app):
    app.wait_text("First")
    first = app.find("First").rect[1]
    drag(app, app.find("one 8"), 0, -300)
    app.expect(app.find("one 8").rect[1] < first + 700, "it scrolled")
    app.expect(abs(app.find("First").rect[1] - first) < 3, "the header stays at the top")


def pick(app):
    app.tap_text("single 1")
    app.wait_text("one 1 many ")
    app.tap_text("multi 0")
    app.tap_text("multi 2")
    app.wait_text("one 1 many 0,2")
    app.tap_text("multi 0")
    app.wait_text("one 1 many 2")


def form(app):
    for t in ["Person", "Number", "42", "Ann off", "Count 2"]:
        app.wait_text(t)
    number, value = app.find("Number"), app.find("42")
    app.expect(value.rect[0] > number.rect[2] + 100 and abs(value.rect[1] - number.rect[1]) < 4, "the value stands at the other side")
    if not any("Toggle<" in g for g in app.gaps()):  # of Controls/
        app.tap_node([n for n in app.nodes() if n.role == "Switch"][0])
        app.wait_text("Ann on")
    app.tap_text("More")
    app.wait_text("hidden text")
    app.tap_text("More")
    app.no_text("hidden text")


def scroll(app):
    was = app.wait_text("line 9").rect[1]
    drag(app, app.find("line 6"), 0, -200, 600)
    by = was - app.find("line 9").rect[1]
    app.expect(by > 150, f"scrolled by {by}")
    if not app.find("before iOS 18"):
        app.wait_for("the offset", lambda: app.find(f"y {by // 2}") or app.find(f"y {by // 2 + 1}") or app.find(f"y {by // 2 - 1}"))
    app.wait_text("h0")
    app.expect(not app.find("h50"), "columns that are out of sight are not there")
    drag(app, app.find("h2"), -400, 0)
    app.no_text("h0")


def grids(app):
    a, b = app.wait_text("g0"), app.find("g1")
    app.expect(b.rect[1] == a.rect[1] and b.rect[0] > a.rect[0], "beside each other")
    app.expect(app.find("g5").rect[1] > a.rect[1], "in more than one line")
    app.expect(not app.find("g150"), "not all of them")


def pinned(app):
    app.wait_text("Head 0")
    top = app.find("Head 0").rect[1]
    drag(app, app.find("cell 0 12"), 0, -300)
    app.expect(app.find("cell 0 12").rect[1] < 700, "it scrolled")
    app.expect(abs(app.find("Head 0").rect[1] - top) < 3, "the header is pinned")


def paging(app):
    app.wait_text("page 0")
    p = app.wait_text("P0")
    x = (p.rect[0] + p.rect[2]) // 2
    drag(app, p, -width(app) // 2, 0, 200)
    app.wait_text("page 1")
    p = app.find("P1")
    app.expect(abs((p.rect[0] + p.rect[2]) // 2 - x) < 5, "it rests on a page")
    app.tap_text("page three")
    app.wait_text("P3")
    app.wait_text("page 3")


def outline(app):
    app.wait_text("Notes")
    app.expect(not app.find("Jazz"), "closed at first")
    app.tap_text("Music")
    app.wait_text("Jazz")
    app.expect(app.find("Jazz").rect[0] > app.find("Music").rect[0], "a step further in")
    app.tap_text("Rock")
    app.wait_text("Song")
    app.tap_text("Music")
    app.no_text("Song")


def search(app):
    app.wait_text("Carl")
    app.tap_text("Find a name")
    app.type("B")
    app.no_text("Anna")
    app.tap_text("Bertha")
    app.wait_text("scope 0 text Bert")
    app.tap_text("Some")
    app.wait_text("scope 1 text Bert")
    app.tap_text("Cancel")
    app.wait_text("Carl")


def refresh(app):
    drag(app, app.wait_text("loaded 0"), 0, 700, 600)
    app.wait_text("loaded 1")
    drag(app, app.find("loaded 1"), 0, 700, 1500)
    app.wait_text("loaded 2")
    app.settle()
    app.expect(app.find("loaded 2"), "one pull refreshed more than once")


def nothing(app):
    app.wait_text("Nothing Here")
    app.wait_text("Try another one.")


def table(app):
    app.wait_text("Ann")
    app.expect(not app.find("30"), "an iPhone shows the first column")
    app.tap_text("Bo")
    app.wait_text("picked 2")


def written(app):
    app.wait_text("Known")
    app.wait_text("Folded")
    app.expect(app.find("Ann") and not app.find("Zed") and not app.find("Eve"), "a folded section has its heading only")
    app.tap_text("Bo")
    app.wait_text("chose 2 ")
    app.tap_text("Unfold")
    app.wait_text("Zed")
    app.tap_text("Add")
    app.wait_text("Eve")
    app.settle()
    names = [app.find(n).rect[1] for n in ("Known", "Ann", "Cy", "Bo", "Folded", "Zed", "Eve")]
    app.expect(names == sorted(names), f"the rows as they are written: {names}")
    app.tap_text("To Cy")
    app.wait_text("chose 2 Cy")
