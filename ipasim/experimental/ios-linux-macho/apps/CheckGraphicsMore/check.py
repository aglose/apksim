"""The app checks bitmaps, archives and files itself."""


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None))
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if s.startswith("FAIL")] + [line]))
