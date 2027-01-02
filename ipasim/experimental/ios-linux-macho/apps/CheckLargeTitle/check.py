"""A large title goes away as a table scrolls, and the table stays right below the bar, whichever way it is kept out of its reach."""
import re

from apptest import App

ENV = {"PIN": "opaque"}


def places(app):
    app.settle()
    was = len(app.log)
    return app.wait_for("the places", lambda: next((tuple(map(int, m.groups())) for s in app.log[was:] for m in [re.search(r"bar to (\d+), table from (\d+)", s)] if m), None))


def check(app):
    one(app)
    other = App(app.ipa, app.name, env={"PIN": "safe"})
    try:
        one(other)
        other.quit()
    finally:
        other.close()


def one(app):
    app.wait_text("Row 0")
    bar, table = places(app)
    app.expect(bar == table, f"at first the bar ends at {bar} and the table begins at {table}")
    app.cmd("swipe 400 1300 400 900 300")
    app.no_text("Row 0")
    small, table = places(app)
    app.expect(small == table == bar - 52, f"scrolled, the bar ends at {small} and the table begins at {table}")
    app.cmd("swipe 400 500 400 1500 200")
    app.wait_text("Row 0")
    app.expect(places(app) == (bar, bar), f"back at the top: {places(app)}, not {bar}")
