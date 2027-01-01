"""TextKit 2: its layout is held against TextKit 1's, and a UITextView shows what is told to its text layout manager."""


def check(app):
    app.wait_text("Layout done")
    app.expect(not [s for s in app.log if "FAIL" in s], "\n".join(app.log))
    box = app.find("text")
    x, y = box.rect[:2]
    app.settle()
    app.shot("text")
    # The view of an attachment is a real one, which can be tapped, and moves with the text.
    chip = app.find("chip 0")
    app.expect(chip.rect[0] >= x and chip.rect[1] > y, f"the view of the attachment is at {chip.rect}")
    app.tap_text("chip 0")
    app.wait_text("chip 1")
    app.tap_text("more text")
    app.settle()
    moved = app.find("chip 1").rect
    app.expect(moved[1] > chip.rect[1] + 10, f"the view stays at {moved} when a line is put before it")
    # Fragments of the app's own class: the second paragraph is drawn on a yellow ground, over the width of the text.
    app.wait_for("a yellow ground", lambda: count(app, box, (255, 220, 0)) > 2000)
    # Colours that are only for showing.
    app.expect(count(app, box, (255, 0, 0)) > 100, "the rendering attribute does not show")
    app.tap_text("plain")
    app.settle()
    app.expect(count(app, box, (255, 0, 0)) == 0, "the rendering attribute is still there")
    app.shot("plain")


def count(app, box, colour):
    return sum(n for p, n in app.region(*box.rect).items() if all(abs(a - b) < 12 for a, b in zip(p, colour)))
