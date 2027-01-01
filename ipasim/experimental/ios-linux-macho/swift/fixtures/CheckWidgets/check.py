EXITS = 0


def check(app):
    app.expect("Widget configurations passed" in app.log, app.tail())
