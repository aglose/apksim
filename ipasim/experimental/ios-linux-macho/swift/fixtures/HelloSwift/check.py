"""HelloSwift: UIKit from Swift: a class of the app's own, a target and action, string interpolation."""


def check(app):
    app.wait_text("Hello from Swift")
    app.tap_text("Tap me")
    app.wait_text("Tapped once")
    app.tap_text("Tap me")
    app.tap_text("Tap me")
    app.wait_text("Tapped 3 times")
    app.shot("tapped")
