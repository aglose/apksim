"""Swift classes used from Objective-C and Objective-C classes used from Swift, through the runtime that both share."""
EXITS = 0
SECONDS = 120


def check(app):
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
