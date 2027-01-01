EXITS = 0


def check(app):
    app.expect("shaders checks passed" in app.log, app.tail())
