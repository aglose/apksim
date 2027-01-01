"""MBProgressHUD: every mode, hiding after a delay, completion, grace and least time, the button, UIAppearance."""


def check(app):
    def red(name):
        """How much of the HUD's indicator (above its label) is red."""
        l, t, r, b = app.wait_text(name).rect
        middle, height = (l + r) // 2, b - t
        pixels = app.region(middle - 2 * height, t - 3 * height, middle + 2 * height, t - height // 4)
        return sum(p[0] > 180 and p[1] < 110 and p[2] < 110 for p in pixels) / len(pixels)

    def gone(name):
        app.no_text(name)
        app.settle()  # until it has faded out it takes the touches

    app.wait_text("idle")
    app.cmd("tap-text Load")
    app.wait_text("Loading")
    app.wait_text(r"Parsing data\n(1/1)")
    app.shot("load")
    app.wait_text("loaded")
    gone("Loading")
    app.wait_for("the delegate", lambda: any("delegate: hidden Loading" in s for s in app.log))
    app.cmd("tap-text Message")
    low = app.wait_text("Message here!").rect
    app.expect(low[1] > app.wait_text("Colors").rect[3], f"at the bottom: {low}")
    app.wait_text("message gone")
    gone("Message here!")
    for row, name in (("Pie", "Pie Chart"), ("Ring", "Ring Chart"), ("Bar", "Bar Chart")):
        app.cmd(f"tap-text {row}")
        app.wait_text(name)
        app.wait_for(f"{name} drawn", lambda: red(name) > 0.02)
        app.shot(row.lower())
        app.wait_text(f"{name} at 1.00")
        gone(name)
    app.cmd("tap-text Done")
    app.wait_text("Saved")
    app.shot("done")
    app.wait_text("saved")
    app.cmd("tap-text Cancel")
    app.wait_text("Endless")
    app.settle()  # views that an animation changes take no touches
    app.cmd("tap-text Stop")
    app.wait_text("stopped")
    gone("Endless")
    app.cmd("tap-text Quick Work")
    app.wait_text("quick: not shown")
    app.cmd("tap-text Short Work")
    app.wait_text("brief: stayed")
    app.cmd("tap-text Colors")
    app.wait_text("bezel 180x120, 1 huds")
    app.shot("colors")
    gone("Wide")
