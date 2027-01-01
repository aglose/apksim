"""Scripts in a web view as Swift has them: async and Result forms, replies of an async method, and pages of the app's own scheme."""
GAPS = {'web pages (the plugin "web" is not there: PLUGINS.md)'}
EXITS = 0


def check(app):
    app.expect(any(s.startswith("DONE") and s.endswith(" 0 failed") for s in app.log), app.tail())
