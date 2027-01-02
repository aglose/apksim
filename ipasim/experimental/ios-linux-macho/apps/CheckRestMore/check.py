"""The app checks itself; here are the picker of fonts, a popover that the app draws and the finds that a text view shows as links."""

import math
import re

GAPS = set()


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None))
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
    for text, url in (("2031-02-03 at 5pm", "apx-detected://date/"), ("LH 400", "apx-detected://flight/LH%20400"),
                      ("7 High Street, Oxford OX1 4AA", "https://maps.apple.com/?address=7%20High%20Street"),
                      ("1Z999AA10123456784", "apx-detected://parcel/1Z999AA10123456784")):
        app.tap_text(text)
        app.wait_text(re.compile(re.escape(url)))
    layers(app)
    fonts(app)
    popover(app)
    pencil(app)


def fonts(app):
    app.tap_text("Families")
    app.wait_text("Choose Font")
    app.shot("fonts")
    app.tap_text("Cancel")
    app.wait_text("no font")
    app.tap_text("Families")
    app.wait_text("Choose Font")
    app.tap_text("Courier")
    app.wait_text("picked Courier without a size")
    app.no_text("Choose Font")
    app.tap_text("Russian faces")
    app.wait_text("Choose Font")
    app.shot("faces")
    app.tap_text("Search")
    app.type("helv")
    app.no_text("Arial Bold")
    app.tap_text("Helvetica Bold")
    app.wait_text("picked Helvetica-Bold without a size")
    app.tap_text("Formatting")
    app.tap_text("Helvetica")
    app.wait_text("Choose Font")
    app.no_text("Times New Roman")
    app.tap_text("Menlo")
    app.wait_text("font Menlo 31")
    app.tap_text("Close")
    app.no_text("Format")


def popover(app):
    app.tap_text("Popover")
    app.settle()
    app.shot("popover")
    # The app's bubble, 20 and 10 points around what is in it, its arrow under the middle of the button; the arrow is no part of the content.
    for x, y, want in ((570, 470, (0, 255, 0)), (450, 470, (255, 255, 255)), (336, 640, (0, 255, 0)), (546, 520, (0, 255, 0)), (546, 640, (255, 0, 0))):
        got = app.pixel(x, y)
        app.expect(max(abs(a - b) for a, b in zip(got, want)) < 20, f"at {x},{y} is {got}, not {want}")
    app.tap(200, 1500)
    app.settle()
    app.expect(app.pixel(546, 640) != (255, 0, 0), "the popover is still there")


def pencil(app):
    def at(x, y):  # points of the canvas
        return f"{x * 2:.0f} {(y + 120) * 2:.0f}"

    def drag(*points):
        app.cmd(f"touch down {at(*points[0])} 0")
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            for i in range(1, 7):
                app.cmd(f"touch move {at(x0 + (x1 - x0) * i / 6, y0 + (y1 - y0) * i / 6)} 0")
        app.cmd(f"touch up {at(*points[-1])} 0")
        app.settle()

    def ink(x, y):
        return sum(app.pixel(int(x * 2), int((y + 120) * 2))[:3]) < 200

    app.tap_text("Pencil")
    app.wait_text("2 strokes")
    app.settle()
    app.expect(ink(100, 60) and ink(250, 60), "two lines")
    drag((40, 40), (160, 40), (160, 80), (40, 80), (42, 42))  # around the first
    app.shot("lasso")
    frame = [app.pixel(x, 336) for x in range(120, 280, 2)]  # on its upper edge, which is dashed
    app.expect(any(p[2] > p[0] + 60 for p in frame), f"a blue frame: {frame}")
    drag((100, 60), (100, 160))
    app.expect(not ink(100, 60) and ink(100, 160) and ink(250, 60), "the first has moved, the second has not")
    app.tap(200, (160 + 120) * 2)
    app.wait_text("Cut")
    app.shot("menu")
    app.tap_text("Duplicate")
    app.wait_text("3 strokes")
    app.expect(ink(100, 160) and ink(120, 180), "and is there twice")
    app.settle()
    app.tap(240, (180 + 120) * 2)
    app.tap_text("Delete")
    app.wait_text("2 strokes")
    app.expect(ink(100, 160) and not ink(120, 180), "without the second")
    app.tap_text("Undo")
    app.wait_text("3 strokes")
    app.tap_text("Undo")
    app.wait_text("2 strokes")
    app.tap_text("Undo")
    app.settle()
    app.expect(ink(100, 60) and not ink(100, 160), "where it was at first")

    # Two fingers in the frame turn the first line about its middle, 100, 60, until it stands, and make it half as long again.
    drag((40, 40), (160, 40), (160, 80), (40, 80), (42, 42))
    app.cmd(f"touch down {at(80, 60)} 0")
    app.cmd(f"touch down {at(120, 60)} 1")
    for i in range(1, 11):
        angle, far = math.pi / 2 * i / 10, 20 + i
        x, y = far * math.cos(angle), far * math.sin(angle)
        app.cmd(f"touch move {at(100 - x, 60 - y)} 0")
        app.cmd(f"touch move {at(100 + x, 60 + y)} 1")
    app.settle()
    app.shot("turning")
    app.expect(ink(100, 110) and ink(100, 10) and not ink(135, 60), "it turns under the fingers")
    app.cmd(f"touch up {at(100, 30)} 0")
    app.cmd(f"touch up {at(100, 90)} 1")
    app.settle()
    app.shot("turned")
    app.expect(ink(100, 110) and ink(100, 10) and not ink(135, 60) and not ink(100, 135) and ink(250, 60), "turned, and longer")
    app.tap_text("Undo")
    app.settle()
    app.expect(ink(65, 60) and not ink(100, 100), "as it was")

    # The ruler lies across the middle, its upper edge at 260. A line that wavers near it is straight, and none comes under it.
    app.tap_text("Ruler")
    app.settle()
    app.shot("ruler")
    app.expect(sum(app.pixel(100, (285 + 120) * 2)[:3]) < 740, "a ruler")
    drag((60, 250), (120, 258), (200, 246), (240, 290), (300, 250))
    app.wait_text("3 strokes")
    app.expect(all(ink(x, 256) for x in (80, 120, 200, 240, 280)) and not ink(200, 246), "along the edge")
    drag((100, 300), (100, 400))  # it moves by a finger
    app.wait_text("3 strokes")
    drag((60, 350), (300, 356))
    app.wait_text("4 strokes")
    app.shot("ruled")
    app.expect(ink(80, 356) and ink(290, 356) and ink(240, 256), "along the edge where it is now")
    app.tap_text("Ruler")
    app.settle()
    drag((60, 440), (300, 440))
    app.expect(ink(100, 440), "no ruler, no edge")
    app.tap_text("Leave")
    app.no_text("Leave")


def layers(app):
    app.settle()
    app.shot("layers")

    def near(x, y, want):  # points of the screen
        got = app.pixel(x * 2, y * 2)
        app.expect(max(abs(a - b) for a, b in zip(got, want)) < 6, f"at {x},{y} is {got}, not {want}")

    # The particle in the plane of its layer, and in front of it: twice as far from the middle, twice as large.
    for x, y, red in ((150, 500, True), (158, 500, False), (180, 500, False), (180, 610, True), (188, 610, True), (192, 610, False), (150, 610, False)):
        near(x, y, (255, 0, 0) if red else (255, 255, 255))
    # Pixels of extended range: half the light as sRGB has it, what goes through sRGB as it is, and what is above 1 as 1.
    for x, want in ((40, (188, 255, 0)), (90, (128, 255, 0)), (140, (188, 255, 0))):
        near(x, 680, want)
