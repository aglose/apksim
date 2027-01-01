"""An app and its framework as Xcode builds them for the simulator on a Mac with an Apple processor: the same code, for another platform."""


def check(app):
    app.wait_text("0 failed")
