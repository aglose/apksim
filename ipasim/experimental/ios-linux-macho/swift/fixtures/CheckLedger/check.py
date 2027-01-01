EXITS = 0


def check(app):
    app.expect("Ledger saved" in app.log, app.tail())
    app.launch()
    app.wait_exit(0, 30)
    app.expect("Ledger reloaded" in app.log, app.tail())
