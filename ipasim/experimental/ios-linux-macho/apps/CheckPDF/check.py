"""The app reads files and checks what they hold and how their pages look; here is that a page reaches the screen."""

# Page 1 of plain.pdf, from its top left.
GAPS = {"CGPDFDocument: a page with too much on it, which is not drawn to its end", "CGPDFDocument: a pattern with more than 20000 tiles"}  # of the hostile files
PIXELS = ((25, 25, (255, 0, 0)), (15, 74, (0, 0, 255)), (25, 64, (255, 255, 255)), (180, 144, (0, 0, 0)))


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None))
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if s.startswith("FAIL")] + [line]))
    app.expect(set(app.gaps()) == GAPS, f"{app.gaps()} were reported")
    app.settle()
    width, height, size, rows = app.pixels()
    n = app.wait_for("the page", lambda: next((n for n in app.nodes() if "Page" in (n.text, n.desc)), None))
    left, top, right, bottom = n.rect
    k = (right - left) / 200
    for x, y, color in PIXELS:
        at = (left + int((x + .5) * k)) * size
        c = tuple(rows[top + int((y + .5) * k)][at:at + 3])
        app.expect(all(abs(a - b) <= 3 for a, b in zip(c, color)), f"the page at {x},{y} is {c}, not {color}")
