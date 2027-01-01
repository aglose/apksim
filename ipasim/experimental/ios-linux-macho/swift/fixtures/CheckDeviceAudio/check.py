EXITS = 0


def check(app):
    app.expect("DeviceAudio OK" in app.log, app.tail())
