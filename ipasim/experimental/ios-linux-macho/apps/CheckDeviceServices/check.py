EXITS = 0
GAPS = {
    "CoreHaptics: no haptic engine",
    "MediaPlayer: now playing information stays in the app",
    "MediaPlayer: remote controls unavailable",
    "PassKit: a payment button shows a plain title",
    "PassKit: payment authorization unavailable",
}


def check(app):
    app.expect(app.gaps() == GAPS, app.tail())
    app.expect("Device services OK" in app.log, app.tail())
