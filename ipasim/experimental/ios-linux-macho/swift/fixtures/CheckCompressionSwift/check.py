EXITS = 0


def check(app):
    app.expect("Swift Compression OK" in app.log, app.tail())
