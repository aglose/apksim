EXITS = 0


def check(app):
    app.expect("metal numbers agree" in app.log, app.tail())
