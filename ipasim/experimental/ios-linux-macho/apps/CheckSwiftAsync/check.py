"""Swift concurrency in an app: tasks, actors, groups, cancelling, streams, the clocks and the main actor on the main run loop."""
EXITS = 0
SECONDS = 120


def check(app):
    lines = [s for s in app.log if s.startswith("FAIL")]
    app.expect(not lines, "\n".join(lines))
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
