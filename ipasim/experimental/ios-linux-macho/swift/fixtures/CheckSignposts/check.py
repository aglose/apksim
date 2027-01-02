EXITS = 0
GAPS = {"OSLog: signpost recording unavailable"}


def check(app):
    app.expect("Signpost checks passed" in app.log, app.tail())
