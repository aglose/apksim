"""A game that is only played sideways: its Info.plist has no upright orientation, so its screen starts wide."""


def check(app):
    app.wait_text("Hits: 0")
    app.expect(any("game of 852x393 on a screen of 852x393" in s for s in app.log), "wide before the first view")
    width, height = app.pixels()[:2]
    app.expect((width, height) == (1704, 786), f"the picture is wide: {width}x{height}")
    app.shot("start")

    def hit(times):
        for i in range(times):
            app.tap_node(app.wait_text("Dot"))
            app.wait_text(f"Hits: {i + 1}")

    hit(5)  # round the corners
    app.tap(width // 2 - 300, height // 2)
    app.wait_text("after 5")
    app.shot("missed")
    app.cmd("rotate portrait")  # an alert has a window of its own, which would allow it
    app.settle()
    app.expect(app.pixels()[0] == width, "it stays wide in an upright device")
    app.tap_text("Again")
    app.wait_text("Best: 5")
    app.cmd("rotate landscape")
    app.settle()
    hit(1)
    app.relaunch()
    app.wait_text("Best: 5")
