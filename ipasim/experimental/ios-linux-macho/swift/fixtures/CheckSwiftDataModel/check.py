EXITS = 0


def check(app):
    app.expect("Notebook saved" in app.log, app.tail())
    app.launch()
    app.wait_exit(0, 30)
    app.expect("Notebook reloaded" in app.log, app.tail())
