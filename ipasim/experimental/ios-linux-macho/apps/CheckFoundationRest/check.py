"""The app checks itself."""

GAPS = {"NSLinguisticTagger: the stems of words"}
ARGS = ["--permissions", "allow"]


def check(app):
    line = app.wait_for("the result", lambda: next((s for s in app.log if s.endswith(" failed")), None), 60)
    app.expect(line.endswith(", 0 failed"), "\n".join([s for s in app.log if "FAIL" in s] + [line]))
