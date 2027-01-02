"""PencilKit: values, pictures and data of drawings, then a canvas that a finger draws, rubs, scrolls and zooms on, and the tool picker."""
import re
import time

GAPS = {"PencilKit: a drawing in Apple's form is not read"}


def check(app):
    k, top = 2, 120

    def at(x, y):  # points of the canvas while it has not scrolled
        return f"{x * k:.0f} {(y + top) * k:.0f}"

    def stroke(*points, finger=0):
        app.cmd(f"touch down {at(*points[0])} {finger}")
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            for i in range(1, 9):
                app.cmd(f"touch move {at(x0 + (x1 - x0) * i / 8, y0 + (y1 - y0) * i / 8)} {finger}")
        app.cmd(f"touch up {at(*points[-1])} {finger}")
        app.settle()

    def ink(x, y):
        return sum(app.pixel(int(x * k), int((y + top) * k))[:3]) < 200

    app.expect(not [s for s in app.log if s.startswith("FAIL")], "\n".join(s for s in app.log if s.startswith("FAIL")))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
    app.wait_text("0 strokes ")

    # A finger draws; while it is down the ink is there already.
    app.cmd(f"touch down {at(50, 250)}")
    for x in range(60, 260, 10):
        app.cmd(f"touch move {at(x, 250)}")
    app.settle()
    app.expect(ink(150, 250) and not ink(150, 260), "the line shows while it is drawn")
    app.cmd(f"touch up {at(250, 250)}")
    app.wait_text("1 strokes bde")
    stroke((60, 300), (120, 420), (180, 300), (240, 420))
    app.wait_text("2 strokes bdebde")
    app.expect(ink(150, 250) and not ink(150, 300) and not ink(20, 250), "two strokes")
    app.keep("drawn")

    # The eraser takes a piece out of the first one, and the pixels come back with undo.
    app.tap_text("Rub")
    stroke((150, 230), (150, 270))
    app.expect(not ink(150, 250) and ink(100, 250) and ink(200, 250), "a gap in the line")
    app.keep("rubbed")
    app.tap_text("Undo")
    app.settle()
    app.expect(ink(150, 250), "the line is whole again")
    app.tap_text("Redo")
    app.settle()
    app.expect(not ink(150, 250) and ink(100, 250), "and rubbed again")
    app.tap_text("Whole")
    stroke((100, 240), (100, 260))
    app.expect(app.find(re.compile("^1 strokes")) and not ink(200, 250), "the whole stroke went")
    app.tap_text("Undo")
    app.settle()
    app.expect(app.find(re.compile("^2 strokes")) and ink(200, 250) and not ink(150, 250), "and came back as it was")

    # Written and read; a picture of it.
    app.tap_text("Save")
    app.settle()
    app.expect(app.find(re.compile("^0 strokes")) and not ink(100, 250), "an empty canvas")
    inside = app.region(303 * k, 133 * k, 377 * k, 207 * k)  # the picture, a fifth as large
    app.expect(100 < sum(n for c, n in inside.items() if sum(c) < 400) < 1000, "a picture of the drawing")
    app.tap_text("Load")
    app.settle()
    app.expect(app.find(re.compile("^2 strokes")) and ink(100, 250) and not ink(150, 250), "the drawing from its data")

    # Zoomed out, which leaves the offset as it was: the ink is half as large at once, and a line lies where the finger was.
    app.tap_text("Out")
    app.settle()
    app.expect(ink(50, 125) and ink(110, 125) and not ink(75, 125) and not ink(100, 250), "half as large")
    app.tap_text("Wide")
    stroke((60, 300), (150, 300))
    app.expect(app.find(re.compile("^3 strokes")) and ink(100, 300), "a line while zoomed out")
    app.keep("small")
    app.tap_text("Back")
    app.settle()
    app.expect(ink(200, 600) and ink(100, 250) and not ink(100, 300), "the line where it was drawn")
    app.tap_text("Undo")
    app.settle()
    app.expect(app.find(re.compile("^2 strokes")) and not ink(200, 600), "without it")

    # An eraser along the middle of a wide line leaves two bands. Each can be rubbed, and what is left of it is still the stroke.
    app.tap_text("Wide")
    stroke((60, 520), (300, 520))
    app.tap_text("Thin")
    stroke((40, 520), (320, 520))
    app.expect(ink(180, 512) and not ink(180, 520) and ink(180, 528), "two bands")
    stroke((180, 500), (180, 512))
    app.expect(not ink(180, 512) and ink(180, 528) and ink(100, 512), "a gap in the upper one")
    app.tap_text("Whole")
    stroke((100, 526), (100, 529))
    app.expect(app.find(re.compile("^2 strokes")) and not ink(180, 528), "the whole stroke, by its lower band")
    app.tap_text("Wide")
    stroke((60, 520), (300, 520))
    app.tap_text("Rub")
    stroke((30, 515), (330, 515))
    app.expect(app.find(re.compile("^3 strokes")) and not ink(180, 525) and ink(180, 531), "a narrow band at the edge")
    stroke((30, 535), (330, 535))
    app.expect(app.find(re.compile("^2 strokes")) and not ink(180, 531), "nothing is left")

    # Two fingers scroll, and nothing is drawn by the first of them.
    app.cmd(f"touch down {at(100, 500)} 0")
    app.cmd(f"touch down {at(200, 500)} 1")
    for y in range(490, 390, -10):
        app.cmd(f"touch move {at(100, y)} 0")
        app.cmd(f"touch move {at(200, y)} 1")
    for _ in range(6):
        app.cmd(f"touch move {at(200, 400)} 1")
        time.sleep(0.03)
    app.cmd(f"touch up {at(100, 400)} 0")
    app.cmd(f"touch up {at(200, 400)} 1")
    app.settle()
    app.expect(app.find(re.compile("^2 strokes")) and not ink(100, 250), "scrolled")
    app.keep("scrolled")

    # The palette comes with the first responder; what is picked there is the canvas's tool.
    app.tap_text("Pick")
    app.wait_text("2 strokes picker")
    app.tap_text("Marker")
    app.wait_text("2 strokes marker")
    app.settle()
    stroke((60, 60), (300, 60))
    app.expect(app.find(re.compile("^3 strokes")), "a stroke of the marker")
    app.keep("picker")
    app.tap_text("Zoom")
    app.settle()
    app.keep("zoomed")
    app.expect(ink(200, 500) and ink(200, 495) and not ink(300, 500) and not ink(100, 250), "twice as large, with the gap")
    app.tap_text("Wide")
    stroke((60, 300), (200, 300))  # above the palette
    app.expect(app.find(re.compile("^4 strokes")) and ink(130, 280) and ink(130, 320) and not ink(260, 300), "a stroke while zoomed in")
    app.expect(app.gaps() == GAPS, app.gaps())
