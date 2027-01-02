EXITS = 0


def check(app):
    app.expect("Network OK" in app.log, app.tail())
