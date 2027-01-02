"""Sketch: strokes, undo, layers, the sticker's gestures and menu, and the exported picture, checked by its pixels."""
import re
import time

from apptest import read_png

INK, RED, GREEN, BLUE, WHITE = (28, 28, 31), (230, 56, 51), (41, 158, 79), (26, 77, 217), (255, 255, 255)
STAR = (255, 204, 0)


def near(a, b, tolerance=12):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def node(app, text, role=None):
    """The view with this text or label; `nodes` writes one that has a value too as "label (value)"."""
    def find():
        for n in app.nodes():
            says = text in (n.text, n.desc) or n.desc.startswith(text + " (")
            if says and (role is None or n.role.lower() == role):
                return n
    return app.wait_for(f"{text!r}", find)


def center(n):
    l, t, r, b = n.rect
    return (l + r) // 2, (t + b) // 2


def expect_pixel(app, x, y, color, what, tolerance=12):
    c = app.pixel(x, y)
    app.expect(near(c, color, tolerance), f"{what}: the pixel at {int(x)},{int(y)} is {c}, not {color}")


def draw(app, points):
    """One stroke through the points, a finger that does not hurry."""
    app.cmd("touch down %d %d" % points[0])
    for (x1, y1), (x2, y2) in zip(points, points[1:]):
        for i in range(1, 9):
            app.cmd(f"touch move {x1 + (x2 - x1) * i // 8} {y1 + (y2 - y1) * i // 8}")
            time.sleep(0.008)
    app.cmd("touch up %d %d" % points[-1])
    app.settle()


def long_press(app, x, y):
    app.cmd(f"touch down {x} {y}")
    time.sleep(1)
    app.cmd(f"touch up {x} {y}")
    app.settle()


def check(app):
    status, ink = app.wait_text("Layer 1: 0 strokes"), node(app, "Ink")
    top, bottom, width = status.rect[3] + 8, ink.rect[1] - 40, app.pixels()[0]
    app.expect(bottom - top > 700, f"the canvas from {top} to {bottom}")
    y1, y2, y3 = top + 100, top + 300, top + 500
    app.shot("empty")
    w, h = app.pixels()[:2]
    app.expect(min(app.pixel(w // 2, h - 60)) >= 240, "the white view does not reach under the toolbar")
    expect_pixel(app, 300, y1, WHITE, "empty canvas")

    # A line and a curve, in two colours.
    draw(app, [(150, y1), (650, y1)])
    app.wait_text("Layer 1: 1 stroke")
    expect_pixel(app, 400, y1, INK, "the first line")
    expect_pixel(app, 152, y1 - 5, INK, "the round end of the first line", 40)
    expect_pixel(app, 400, y1 + 14, WHITE, "below the first line")
    app.tap_text("Red")
    slider = node(app, "Width")
    l, t, r, b = slider.rect
    thumb = l + (r - l - 56) * 6 // 38 + 28
    app.cmd(f"drag {thumb} {(t + b) // 2} {r + 60} {(t + b) // 2} 400")
    app.settle()
    app.wait_text("40 pt")
    draw(app, [(150, y2), (400, y2 + 100), (650, y2)])
    app.wait_text("Layer 1: 2 strokes")
    expect_pixel(app, 152, y2, RED, "the start of the wide stroke")
    expect_pixel(app, 648, y2, RED, "the end of the wide stroke")
    expect_pixel(app, 275, y2 + 50, RED, "the middle of the wide stroke's first half")
    expect_pixel(app, 400, y2 + 10, WHITE, "inside the bend")
    app.shot("two-strokes")

    # A touch that does not move is a dot.
    app.tap_text("Green")
    app.tap(400, y3)
    app.wait_text("Layer 1: 3 strokes")
    expect_pixel(app, 400, y3, GREEN, "the dot")
    expect_pixel(app, 430, y3, GREEN, "the dot's right side")
    expect_pixel(app, 450, y3, WHITE, "beside the dot")

    # Undo and redo, one stroke at a time, with the actions' names.
    node(app, "Undo Draw")
    app.tap_text("Undo Draw")
    app.wait_text("Layer 1: 2 strokes")
    expect_pixel(app, 400, y3, WHITE, "the dot after undo")
    expect_pixel(app, 152, y2, RED, "the stroke before it after undo")
    app.tap_text("Undo Draw")
    app.wait_text("Layer 1: 1 stroke")
    expect_pixel(app, 152, y2, WHITE, "the stroke after the second undo")
    app.tap_text("Redo Draw")
    app.tap_text("Redo Draw")
    app.wait_text("Layer 1: 3 strokes")
    expect_pixel(app, 400, y3, GREEN, "the dot after redo")
    app.tap_text("Clear")
    app.wait_text("Layer 1: 0 strokes")
    expect_pixel(app, 152, y2, WHITE, "the cleared canvas")
    app.tap_text("Undo Clear Layer")
    app.wait_text("Layer 1: 3 strokes")
    node(app, "Redo Clear Layer")
    expect_pixel(app, 152, y2, RED, "after undoing Clear")

    # A second layer covers the first; hiding it shows the first again.
    app.tap_text("Layers")
    app.wait_text("New strokes go to the selected layer.")
    app.wait_text("3 strokes")
    app.tap_text("Add Layer")
    app.wait_text("Layer 2")
    app.shot("layers")
    app.tap_text("Done")
    app.no_text("New strokes go to the selected layer.")
    app.wait_text("Layer 2: 0 strokes")
    app.tap_text("Blue")
    draw(app, [(275, y2 - 60), (275, y2 + 160)])
    app.wait_text("Layer 2: 1 stroke")
    expect_pixel(app, 275, y2 + 50, BLUE, "layer 2 over layer 1")
    app.tap_text("Layers")
    app.wait_text("1 stroke")
    app.expect(node(app, "Layer 2").rect[1] < node(app, "Layer 1").rect[1], "the top layer is not the first row")
    app.tap_node(node(app, "Show Layer 2"))
    app.tap_text("Done")
    app.no_text("New strokes go to the selected layer.")
    expect_pixel(app, 275, y2 + 50, RED, "layer 1 when layer 2 is hidden")
    app.tap_text("Layers")
    app.tap_node(node(app, "Show Layer 2"))
    app.tap_text("Done")
    app.no_text("New strokes go to the selected layer.")
    expect_pixel(app, 275, y2 + 50, BLUE, "layer 2 shown again")

    # The sticker: moved by one finger, scaled by two, its strokes not drawn on the canvas below.
    app.tap_text("Add Star")
    x, y = center(node(app, "Star"))
    app.expect(abs(x - width // 2) <= 2, f"the star is at {x},{y}")
    expect_pixel(app, x, y, STAR, "the star")
    app.shot("star")
    app.cmd(f"drag {x} {y} {x + 150} {y + 200} 500")
    app.settle()
    moved = center(node(app, "Star"))
    app.expect(abs(moved[0] - x - 150) <= 24 and abs(moved[1] - y - 200) <= 24, f"dragged from {x},{y} by 150,200 to {moved}")
    app.wait_text("Star: 100 %, 0°")
    size = node(app, "Star").rect
    app.cmd(f"pinch {moved[0]} {moved[1]} 60 120 500")
    app.settle()
    n = app.wait_text(re.compile(r"^Star: \d+ %"))
    scale = int(re.search(r"(\d+) %", n.text)[1])
    app.expect(150 <= scale <= 210, f"a pinch to twice the size: {n.text}")
    grown = node(app, "Star").rect
    app.expect(abs((grown[2] - grown[0]) - (size[2] - size[0]) * scale / 100) <= 4, f"{scale} % of {size} is {grown}")
    app.shot("star-scaled")
    app.tap_text("Undo Move Sticker")
    app.expect(near(node(app, "Star").rect, size, 2), "undoing the pinch")
    app.expect(near(center(node(app, "Star")), moved, 2), "undoing the pinch moved the star")
    app.tap_text("Undo Move Sticker")
    app.expect(near(center(node(app, "Star")), (x, y), 2), "undoing the drag")
    node(app, "Undo Add Sticker")

    # Its menu, from a long press.
    expect_pixel(app, x, y - 70, STAR, "the upper point of the star")
    app.expect(not near(app.pixel(x, y + 70), STAR), "the star has a lower point")
    long_press(app, x, y)
    app.wait_text("Duplicate")
    app.shot("menu")
    app.tap_text("Turn Upside Down")
    app.no_text("Duplicate")
    expect_pixel(app, x, y + 70, STAR, "the lower point of the turned star")
    app.expect(not near(app.pixel(x, y - 70), STAR), "the turned star has an upper point")

    # The picture on disk: the canvas at two pixels a point, with layers and star.
    app.tap_text("Export")
    app.wait_text(re.compile(r"^Saved Sketch 1\.png, "))
    path = app.data / "Documents" / "Sketch 1.png"
    app.expect(path.exists(), f"no {path}")
    w, h, ch, rows = read_png(path.read_bytes())
    app.wait_text(f"Saved Sketch 1.png, {w} × {h}")
    app.expect(w == width, f"the picture is {w} pixels wide")
    at = lambda px, py: tuple(rows[py - top][px * ch:px * ch + 3])  # noqa: E731
    for px, py, color, what in ((400, y1, INK, "line"), (648, y2, RED, "wide stroke"), (275, y2 + 50, BLUE, "layer 2"),
                                (x, y, STAR, "star"), (x, y + 70, STAR, "star's lower point"), (20, y3, WHITE, "paper")):
        app.expect(near(at(px, py), color), f"the {what} in the exported picture is {at(px, py)}, not {color}")
    app.tap_text("Export")
    app.wait_text(re.compile(r"^Saved Sketch 2\.png, "))

    # Delete from the menu, then everything else as it was after a relaunch.
    long_press(app, x, y)
    app.tap_text("Delete")
    app.no_text(re.compile(r"^Star"))
    app.tap_text("Undo Delete Sticker")
    node(app, "Star")
    app.relaunch()
    app.wait_text("Layer 2: 1 stroke")
    expect_pixel(app, 275, y2 + 50, BLUE, "layer 2 after a relaunch")
    expect_pixel(app, 648, y2, RED, "layer 1 after a relaunch")
    expect_pixel(app, x, y + 70, STAR, "the turned star after a relaunch")
    app.tap_node(node(app, "Undo"))  # nothing to undo: the title has no action's name, and the button does nothing
    app.wait_text("Layer 2: 1 stroke")
    app.shot("relaunched")
