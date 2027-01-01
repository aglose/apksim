import time

import apptest

GAPS = set()


def middle(node):
    a, b, c, d = node.rect
    return (a + c) // 2, (b + d) // 2


def drag(app, start, end):
    """A long press at `start` that is carried to `end`."""
    app.cmd("touch down %d %d" % start)
    time.sleep(0.8 * apptest.SLOW ** 0.5)
    for i in range(1, 6):
        app.cmd("touch move %d %d" % tuple(a + (b - a) * i // 5 for a, b in zip(start, end)))
    app.cmd("touch up %d %d" % end)
    app.settle()


def check(app):
    app.wait_text("documents done", 20)

    # The picker, on the folder Files.
    app.tap_text("Pick")
    app.wait_text("data.json")
    app.tap_text("data.json")  # of another type: nothing happens
    app.tap_text("Letters")
    app.tap_text("dear.txt")
    app.wait_text("picked dear.txt dear in place")
    app.tap_text("Copy")
    app.tap_text("Letters")
    app.tap_text("dear.txt")
    app.wait_text("picked dear.txt dear copied")
    app.tap_text("Export")
    app.tap_text("Save")
    app.wait_text("picked out.txt out in place")
    app.tap_text("Pick")
    app.wait_text("out.txt")
    app.tap_text("Cancel")
    app.wait_text("cancelled")

    app.tap_text("Preview")
    app.wait_text("dear.txt")
    app.wait_text("dear")
    app.tap_text("Next")
    app.wait_text("data.json")
    app.wait_text("{}")
    app.tap_text("Next")
    app.wait_text("leaflet.pdf")
    x, y, right, _ = app.find("Page 1 of 4").rect
    side = right - x
    app.expect(app.pixel(x + side / 2, y + side / 4) == (255, 0, 0) and app.pixel(x + side / 2, y + side * .75) == (255, 255, 255), "a PDF's first page")
    app.expect(not app.find("Page 4 of 4"), "a page that is not on the screen has a view")
    app.cmd(f"swipe {int(x + side / 2)} {int(y + side * 1.5)} {int(x + side / 2)} {int(y)} 300")
    app.settle()
    app.expect(app.find("Page 4 of 4"), "the last page after a swipe")
    app.tap_text("Done")
    app.wait_text("preview closed")

    app.tap_text("AirPlay")
    app.tap_text("Cancel")
    app.wait_text("routes closed")

    source, target = middle(app.wait_text("Source")), middle(app.wait_text("Target"))
    drag(app, source, target)
    app.wait_text("begin enter perform end2 conclude")
    app.wait_text("carried")
    drag(app, source, (source[0], source[1] + 20))
    app.wait_text("begin end0")

    drag(app, middle(app.wait_text("Row A")), middle(app.wait_text("Row C")))
    app.wait_text("Row B, Row C, Row A")
    app.expect(app.gaps() == GAPS, app.gaps())
    app.expect(not any("FAIL " in line for line in app.log), app.tail())
