"""Masonry: relations, multipliers, insets, priorities, arrays, margins, update and remake with animation, scroll views and rows that size themselves."""
import re


def check(app):
    app.wait_text("ready")
    app.settle()
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    a = app.wait_text("A").rect
    origin = (a[0] / scale - 10, a[1] / scale - 10)

    def at(name):
        l, t, r, b = app.wait_text(name).rect
        return l / scale - origin[0], t / scale - origin[1], (r - l) / scale, (b - t) / scale

    def lies(name, *want):
        app.wait_for(f"{name} at {want}, now {at(name)}", lambda: all(w is None or abs(g - w) < 1 for g, w in zip(at(name), want)), 4)

    lies("A", 10, 10, 100, 80)
    lies("Ain", 20, 15, 70, 60)
    lies("B", 120, 30, 50, 40)
    lies("C", 180, 10, 160, 80)
    lies("P", 10, 100, 120, 30)
    lies("Q", 140, 100, 70, 30)
    big = at("Big")
    app.expect(abs(big[0] + big[2] - 340) < 1 and at("Hugging text")[2] < 110, "labels have the size of their text")
    app.expect(big[1] + 5 < at("Hugging text")[1] < big[1] + 16, f"the baselines: {big} {at('Hugging text')}")
    third = (350 - 40) / 3
    for i in range(3):
        lies(f"D{i + 1}", 10 + i * (third + 10), 140, third, 30)
        lies(f"E{i + 1}", 20 + i * 125, 180, 60, 30)
    lies("F", 30, 220, 270, 50)
    lies("G", 42, 226, 270 - 36, 26)
    lies("Grows", 10, 290, 40, 40)
    lies("Moves", 10, 340, 60, 30)
    lies("Kept", 10, 400, 60, 30)
    app.shot("stage")
    app.tap_text("Grow")
    app.wait_text("grown 40 to 240, animated, same constraints")
    lies("Grows", 10, 290, 240, 40)
    app.tap_text("Move")
    app.wait_text("moved away")
    lies("Moves", 280, 460, 60, 30)
    app.tap_text("Move")
    app.wait_text("moved back")
    lies("Moves", 10, 340, 60, 30)
    app.tap_text("Free")
    app.wait_text("freed: described by key")
    lies("Kept", 50, 400, 200, 30)
    app.tap_text("Next")
    app.wait_text("content fits, rows grow")
    app.shot("rows")
    app.tap_text("Close")
    app.no_text("content fits, rows grow")
    app.expect(not any("Unable to simultaneously" in s for s in app.log), "no constraints conflict")
