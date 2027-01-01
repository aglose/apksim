"""Swift across an app and two frameworks in it, one of them built with library evolution."""
EXITS = 0
SECONDS = 120


def check(app):
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
