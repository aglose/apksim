"""Tables and controls: what the app checks by itself at launch, then what needs a finger."""
ENV = {"CHECK_CONTROLLERS": "1"}
GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def node(app, text):
    """The view with this text or label; a control's value follows its label in brackets."""
    def named(n):
        return text in (n.text, n.desc) or any((s or "").startswith(text + " (") for s in (n.text, n.desc))
    return app.wait_for(f"{text!r}", lambda: next((n for n in app.nodes() if named(n)), None))


def row(app, text):
    l, t, r, b = node(app, text).rect
    return (l + r) // 2, (t + b) // 2


def result(app, launch):
    app.wait_text("Check controllers")
    app.settle()
    app.cmd("tap-text Check controllers")  # and no settling: the checks show one screen after the other
    last = app.wait_for("the result", lambda: [s for s in app.log if s.endswith(" failed")][launch:], 240)[0]
    app.expect(last.endswith(" 0 failed"), last)


def check(app):
    result(app, 0)
    width = app.pixels()[0]

    # Selection, by the text, by the empty part of a row, and not at the end of a scroll.
    app.wait_text("ready")
    app.shot("rows")
    app.tap_text("Row 4")
    app.wait_text("selected Row 4")
    app.tap(width * 3 // 4, row(app, "Row 5")[1])
    app.wait_text("selected Row 5")
    x, y = row(app, "Row 9")
    app.cmd(f"drag {x} {y} {x} {y - 300} 300")
    app.settle()
    app.wait_text("selected Row 5")
    app.cmd(f"drag {x} {y - 300} {x} {y + 300} 300")
    app.settle()
    app.tap_text("More Info")
    app.wait_text("detail of Row 1")

    # A swipe shows the actions; a tap beside them closes the row and selects nothing.
    x, y = row(app, "Row 6")
    app.cmd(f"drag {width * 3 // 4} {y} {width // 2} {y} 300")
    app.settle()
    app.wait_text("Delete")
    app.shot("swiped")
    app.tap(width // 4, row(app, "Row 8")[1])
    app.no_text("Delete")
    app.wait_text("detail of Row 1")
    app.cmd(f"drag {width * 3 // 4} {y} {width // 2} {y} 300")
    app.settle()
    app.tap_text("Delete")
    app.wait_text("deleted Row 6")
    app.no_text("Row 6")
    # All the way across does it at once.
    y = row(app, "Row 7")[1]
    app.cmd(f"drag {width - 20} {y} 20 {y} 300")
    app.wait_text("deleted Row 7")
    app.no_text("Row 7")
    y = row(app, "Row 8")[1]
    app.cmd(f"drag {width // 4} {y} {width // 2} {y} 300")
    app.settle()
    app.tap_text("Pin")
    app.wait_text("pinned Row 8")
    app.no_text("Pin")

    # Editing: the minus asks first, the handle at the right moves a row.
    app.tap_text("Edit")
    app.wait_text("Done")
    app.shot("editing")
    app.tap(40, row(app, "Row 2")[1])
    app.tap_text("Delete")
    app.wait_text("deleted Row 2")
    y, to = row(app, "Row 0")[1], row(app, "Row 4")[1]
    app.cmd(f"touch down {width - 40} {y}")
    for i in range(1, 11):
        app.cmd(f"touch move {width - 40} {y + (to - y) * i // 10}")
    app.shot("moving")
    app.cmd(f"touch up {width - 40} {to}")
    app.wait_text("moved 0 to 3")
    app.settle()
    want = ["Row 1", "Row 3", "Row 4", "Row 0", "Row 5", "Row 8"]
    got = [n.text for n in sorted(app.nodes(), key=lambda n: n.rect[1]) if n.text in want]
    app.expect(got == want, f"after moving: {got}")
    app.tap_text("Done")
    app.wait_text("Edit")

    controls(app, width)

    app.relaunch("--device", "iPad")
    result(app, 1)
    columns(app)


def columns(app):
    """On an iPad held upright the list is out of sight: a button shows it over the rest, a tap beside it hides it."""
    app.wait_text("Nothing chosen")
    app.settle()
    app.no_text("Alpha")
    app.tap_text("Show Sidebar")
    app.wait_text("Alpha")
    app.settle()
    app.shot("overlay")
    width, height = app.pixels()[:2]
    app.tap(width - 40, height // 2)
    app.no_text("Alpha")
    app.settle()
    app.cmd("rotate landscape")
    app.wait_text("Alpha")
    app.settle()
    app.shot("columns")
    text = node(app, "Nothing chosen").rect
    app.expect(text[0] > app.pixels()[0] // 2, "the rest is beside the list")
    app.tap_text("Show Sidebar")
    app.no_text("Alpha")


def controls(app, width):
    app.tap_text("More")
    app.wait_text("nothing yet")
    app.settle()
    app.shot("controls")

    # A row that is open when its screen goes away does not keep the table.
    app.tap_text("Rows to open")
    y = row(app, "Open 1")[1]
    app.cmd(f"drag {width * 3 // 4} {y} {width // 2} {y} 300")
    app.settle()
    app.wait_text("Delete")
    app.cmd("back")
    app.wait_text("nothing yet")
    app.wait_for("the end of the table", lambda: "opened table gone" in app.log)

    app.tap(*row(app, "power"))
    app.wait_text("power on")
    l, t, r, b = node(app, "level").rect
    app.cmd(f"drag {l + (b - t) // 2} {(t + b) // 2} {(l + r) // 2} {(t + b) // 2} 300")
    app.wait_text("level 5")
    l, t, r, b = node(app, "count").rect
    for want in ("count 1", "count 2"):
        app.tap(r - 20, (t + b) // 2)
        app.wait_text(want)
    app.tap(l + 20, (t + b) // 2)
    app.wait_text("count 1")
    app.tap_text("Large")
    app.wait_text("size Large")
    l, t, r, b = node(app, "page").rect
    app.tap(r - 4, (t + b) // 2)
    app.wait_text("page 1")
    # A press that ends elsewhere does nothing.
    x, y = row(app, "Press")
    app.cmd(f"touch down {x} {y}")
    app.cmd(f"touch move {x + 200} {y - 300}")
    app.cmd(f"touch up {x + 200} {y - 300}")
    app.wait_text("page 1")
    app.tap(x, y)
    app.wait_text("Press 1")
    app.tap_text("Menu")
    app.shot("menu")
    app.tap_text("Second")
    app.wait_text("second")
    app.no_text("First")

    # More actions than fit scroll under the title.
    app.tap_text("Many")
    app.wait_text("Never mind")
    app.settle()
    x, y = row(app, "Choice 5")
    app.shot("many")
    app.cmd(f"swipe {x} {y} {x} {y - 800} 150")
    app.settle()
    app.tap_text("Choice 20")
    app.wait_text("chose Choice 20")

    app.tap_text("Tabs")
    app.wait_text("This is One")
    more(app, width)

    app.tap_text("Name")
    app.type("abcdefg")
    app.wait_text("ABCDE")
    app.cmd("key ENTER")
    app.wait_text("name ABCDE")
    app.settle()

    # The way back follows the finger: half shown while it is down, nothing done when it turns round.
    y, gone = 1000, app.log.count("panel gone")
    app.cmd(f"touch down 4 {y}")
    for x in range(1, 9):
        app.cmd(f"touch move {4 + width * x // 20} {y}")
    left = node(app, "name ABCDE").rect[0]
    app.expect(left > width // 4, f"the screen does not follow the finger: its text is at {left}")
    app.wait_text("Row 1")
    app.shot("back")
    for x in range(8, 0, -1):
        app.cmd(f"touch move {4 + width * x // 20} {y}")
    app.cmd(f"touch up 4 {y}")
    app.settle()
    app.expect(node(app, "name ABCDE").rect[0] < width // 8, "a cancelled way back")
    app.no_text("Row 1")
    app.expect(app.log.count("panel gone") == gone, "a cancelled way back ended the screen")
    app.cmd(f"drag 4 {y} {width * 3 // 4} {y} 400")
    app.wait_text("Row 1")
    app.no_text("name ABCDE")
    app.wait_for("the end of the panel", lambda: app.log.count("panel gone") > gone)


def more(app, width):
    """Seven tabs: the last three are in a list under More. The second one hides its bar on the way down."""
    app.tap_text("Two")
    app.wait_text("Line 1")
    app.settle()
    x, y = row(app, "Line 9")
    app.cmd(f"drag {x} {y} {x} {y - 400} 400")
    app.settle()
    heads = [n for n in app.nodes() if n.text == "Two" and 0 <= n.rect[1] < 300]
    app.expect(not heads, "the bar is still there after a swipe up")
    app.cmd(f"drag {x} {y - 400} {x} {y} 400")
    app.settle()
    heads = [n for n in app.nodes() if n.text == "Two" and 0 <= n.rect[1] < 300]
    app.expect(heads, "the bar did not come back after a swipe down")

    app.no_text("Five")
    app.tap_text("More")
    app.wait_text("Seven")
    app.shot("more")
    app.tap_text("Five")
    app.wait_text("This is Five")
    app.settle()
    app.tap_text("More")  # of the way back and the tab, whichever comes first
    app.wait_text("Seven")
    app.settle()
    app.tap_text("Six")
    app.wait_text("This is Six")
    app.settle()
    app.tap_text("Deeper")
    app.wait_text("This is Six+")
    app.settle()
    app.shot("under-more")
    app.tap_text("One")
    app.wait_text("This is One")
    app.tap_text("More")  # where it was left
    app.wait_text("This is Six+")
    app.settle()
    app.tap_text("More")  # on already: back to the list
    app.wait_text("Seven")
    app.settle()
    app.tap_text("Leave")
    app.wait_text("chose Choice 20")
    app.settle()
