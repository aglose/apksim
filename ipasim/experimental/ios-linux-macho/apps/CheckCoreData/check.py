"""A second runner process must see the data committed by the first."""
EXITS = 0


def check(app):
    app.expect("created" in app.log, app.tail())
    app.launch()
    app.wait_exit(0, 30)
    app.expect("reloaded" in app.log, app.tail())
