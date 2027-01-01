"""The app checks itself; it ends with one line that says how many checks passed."""


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in list(app.log) if s.endswith(" failed")), None), 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
