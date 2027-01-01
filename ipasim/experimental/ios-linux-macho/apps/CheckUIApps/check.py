"""What the apps written from the documentation showed to be wrong, each on a page that is opened by its name."""


def page(app, name):
    app.cmd("open checkuiapps://" + name)
    app.settle()


def tokens(app):
    page(app, "Tokens")
    app.wait_text("text '' tokens Fig")
    app.tap_text("Add lime")
    app.wait_text("text '' tokens Fig,Lime")
    app.wait_text("Find fruit (Fig, Lime)")  # the field, without its prompt
    app.tap_text("Find fruit")
    app.type("pl")
    app.tap_text("Take plum")
    app.wait_text("text '' tokens Fig,Lime,Plum")
    app.wait_text("Find fruit (Fig, Lime, Plum)")
    app.cmd("key DEL")
    app.wait_text("text '' tokens Fig,Lime")
    app.tap_text("Cancel")
    app.wait_text("text '' tokens ")
    app.wait_text("Find fruit")


def columns(app):
    page(app, "Columns")
    a, b, c, d = app.wait_text("letter 5").rect
    app.cmd(f"tap {(a + c) // 2} {(b + d) // 2} 900")  # held: the row's own menu, though the list looks for one too
    app.tap_text("Like 5 a lot")
    app.wait_text("Letters 10")
    app.tap_text("letter 2")
    app.wait_text("shows 2")
    app.cmd("back")
    app.wait_text("Letters 10")
    app.tap_text("letter 3")
    app.wait_text("shows 3")
    app.tap_text("Throw away")
    app.wait_text("Letters 10")
    app.no_text("Throw away")
    app.tap_text("Edit")
    app.tap_text("letter 1")
    app.tap_text("letter 4")
    app.tap_text("Done")
    w, h = app.pixels()[:2]
    app.cmd(f"swipe 4 {h // 2} {w * 3 // 4} {h // 2}")  # from the edge: back, not what is behind the row
    app.wait_text("the first column")


def place(app, text):
    return next(n.rect[1] for n in app.nodes() if n.text == text)


def history(app):
    page(app, "History")
    app.tap_text("Read")
    app.wait_text("Older lines")
    app.wait_text("at 129, top seen 0")
    assert 206 <= place(app, "day 15") < 230, "the pinned header does not stand below the bar"
    was = place(app, "line 125")
    app.tap_text("Older")
    app.cmd("settle")
    assert abs(place(app, "line 125") - was) < 2, "the row moved when older ones came"
    app.wait_text("at 129, top seen 0")
    app.cmd("drag 400 600 400 1000 400")  # and not only at the end
    app.settle()
    was = place(app, "line 122")
    app.tap_text("Older")
    app.settle()
    assert abs(place(app, "line 122") - was) < 2, "the row moved when older ones came"


def cover(app):
    page(app, "Cover")
    app.tap_text("Cover")
    app.wait_text("above")
    app.settle()
    for y in (10, 1000, 1690):
        shot = app.pixel(10, y)
        assert shot[0] > 200 and shot[1] < 90 and shot[2] < 90, f"not covered at {y}: {shot}"
    app.cmd("swipe 400 800 400 1200")
    app.wait_text("Cover")


def beneath(app):
    page(app, "Beneath")
    a, b, c, d = app.wait_text("row 0").rect
    assert b > 118 + 120, f"the first row is under what stands at the top: {b}"
    grey = app.pixel(6, d)
    for y in (200, 1600):  # the list's own ground, also behind what covers it
        assert app.pixel(6, y) == grey, f"the list does not go on at {y}: {app.pixel(6, y)}, {grey}"
    for _ in range(4):
        app.cmd("swipe 400 1200 400 300")
    app.settle()
    a, b, c, d = app.wait_text("row 29").rect
    assert 1200 < d < 1704 - 68 - 200, f"the last row cannot be scrolled up: {d}"


def square(app):
    page(app, "Square")
    app.wait_text("late 0")
    x, y, z, w = app.wait_text("below the squares").rect
    assert y > 500, f"a square is none any more: {y}"


def bars(app):
    page(app, "Bars")
    where = app.wait_text("two lines").rect, app.wait_text("More").rect
    for go in ("words", "next page"):  # a layout that goes on for ever is a gap, and fails this check
        app.tap_text(go)
        app.settle()
        app.tap_text("Cancel") if go == "words" else app.cmd("back")
        app.settle()
        now = app.wait_text("two lines").rect, app.wait_text("More").rect
        assert now == where, f"the items are not where they were: {where} {now}"


def replace(app):
    page(app, "Replace")
    a, b, c, d = app.wait_text("Swap").rect
    app.cmd(f"tap {(a + c) // 2} {(b + d) // 2}")
    app.wait_for("a soft edge on the way", lambda: len(app.region(0, 850, 400, 851)) > 12)
    app.settle()
    assert len(app.region(0, 850, 400, 851)) < 6, "blurred for good"


def hidden(app):
    for name in ("Hidden", "HiddenPages"):
        page(app, name)
        app.wait_text("first")
        for tap, kept in (("Hide", 1), ("Show", 1), ("Hide", 1), ("Away", 0)):
            app.tap_text(tap)
            app.settle()
            app.tap_text("Count")
            app.wait_text(f"kept {kept}")


def check(app):
    app.wait_text("page none")
    for f in (tokens, columns, history, cover, beneath, square, bars, replace, hidden):
        f(app)
