"""Tables and lists in text, the document menu, the main menu's keys, the menu of a cell, and a configuration that is shared."""

GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def said(app, start, text):
    return [s for s in app.log[start:] if text in s]


def page(app, name):
    was = len(app.log)
    app.cmd("open checktables://" + name)
    app.settle()
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    return was


def hears(app, was, text):
    app.wait_for(f"“{text}” in the log", lambda: said(app, was, text))


def near(pixel, colour, by=25):
    return all(abs(a - b) <= by for a, b in zip(pixel, colour))


def check(app):
    app.wait_text("page none")
    page(app, "Table")
    app.settle()
    table(app)
    page(app, "Parts")
    menus(app)


def table(app):
    app.shot("table")
    row = [app.pixel(2 * x, 2 * y) for x, y in ((40, 84), (200, 84))]
    app.expect(near(row[0], (255, 0, 0), 40) and near(row[1], (0, 255, 0), 40), f"the cells are {row}")
    app.expect(near(app.pixel(2 * 1, 2 * 100), (0, 0, 0), 40), "a cell has no border")
    column = [app.pixel(2 * 230, 2 * y) for y in range(80, 260, 2)]
    app.expect(any(near(p, (0, 255, 255), 40) for p in column), "the last row is not there")
    app.expect(not any(near(p, (255, 255, 0), 40) for p in column), "an empty cell is not hidden")
    marker = [app.pixel(2 * x, 2 * y)[0] for x in range(11, 30) for y in range(424, 438)]
    app.expect(min(marker) < 120, "a list has no markers")


def menus(app):
    app.expect(said(app, 0, "menus Application File Things Edit View Window Help, 1 1"), "the main menu is not built")
    was = page(app, "Menu")
    app.cmd("key r meta")
    hears(app, was, "refreshed")
    app.tap_text("busy")
    hears(app, was, "busy 1")
    before = len(said(app, was, "refreshed"))
    app.raw("key r meta")  # nobody takes it
    app.tap_text("busy")
    hears(app, was, "busy 0")
    app.expect(len(said(app, was, "refreshed")) == before, "a command that is disabled was run")
    app.cmd("key r meta")
    app.wait_for("the command again", lambda: len(said(app, was, "refreshed")) > before)
    app.cmd("tap 200 440")
    app.wait_text("Large")
    app.settle()
    app.tap_text("Large")
    hears(app, was, "size Large")
    app.settle()
    app.tap_text("documents")
    app.wait_text("Take a photo")
    app.settle()
    app.shot("documentmenu")
    app.tap_text("Take a photo")
    hears(app, was, "own option")
    app.settle()
    for choice, text in (("Files", "a picker 1 1"), ("Cancel", "no documents")):
        app.tap_text("documents")
        app.wait_text(choice)
        app.settle()
        app.tap_text(choice)
        hears(app, was, text)
        app.settle()
    app.tap_text("share")
    app.wait_text("A title")
    app.settle()
    app.tap_text("Copy")
    hears(app, was, "shared 1 shared words")
    app.settle()
