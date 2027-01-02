"""HelloUI: a SwiftUI app starts and shows a text, in the middle of the screen."""
import re


def check(app):
    n = app.wait_text("Hello from SwiftUI")
    width = float(re.match(r"(\d+)x", app.cmd("display"))[1])
    app.expect(abs((n.rect[0] + n.rect[2]) / 2 - width / 2) < 3, f"the text is not in the middle: {n.rect}")
    app.shot("first")
