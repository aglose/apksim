"""JavaScriptCore as Swift sees it: names, optionals, closures and exported classes. The program checks itself."""
EXITS = 0


def check(app):
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
