"""A Swift program with an asynchronous main, compiled for release, and the smaller libraries of the language."""
EXITS = 0
SECONDS = 120


def check(app):
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
