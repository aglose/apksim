"""The app checks bitmaps and numbers itself; here is what reaches the screen of a drawn view and of an image view."""

# What the app does on purpose and the kit has no answer for.
GAPS = ["image: a side of more than 32767 pixels, or more than 100 million of them",
        "image: a frame of an animation that needs billions of pixels of the frames before it"]

RED, GREEN, BLUE = (255, 0, 0), (0, 255, 0), (0, 0, 255)
PIXELS = ((10, 10, RED), (190, 190, BLUE), (100, 100, GREEN), (66, 66, RED),
          (100, 64, GREEN), (100, 56, RED), (100, 136, GREEN), (100, 144, BLUE))


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None))
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if s.startswith("FAIL")] + [line]))
    app.expect(app.gaps() >= set(GAPS), f"only {app.gaps()} were reported")
    app.settle()
    width, height, size, rows = app.pixels()
    for name in ("Drawn", "Image"):
        n = app.wait_for(name, lambda: next((n for n in app.nodes() if name in (n.text, n.desc)), None))
        left, top, right, bottom = n.rect
        app.expect(right - left == 200 and bottom - top == 200, f"{name} is at {n.rect}")
        for x, y, color in PIXELS:
            c = tuple(rows[top + y][(left + x) * size:(left + x) * size + 3])
            app.expect(all(abs(a - b) <= 2 for a, b in zip(c, color)), f"{name} at {x},{y} is {c}, not {color}")
