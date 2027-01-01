"""The app checks nearly all of it itself."""
GAPS = {'OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)',  # without the library
        "image: a side of more than 32767 pixels, or more than 100 million of them"}

ARGS = ["--permissions", "allow contacts, allow calendar, allow reminders, allow photos"]


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None), 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if s.startswith("FAIL")] + [line]))
