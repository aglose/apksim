EXITS = 0


def check(app):
    app.expect("session messages passed" in app.log, app.tail())
