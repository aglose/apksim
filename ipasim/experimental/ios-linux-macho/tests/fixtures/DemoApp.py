"""fixtures/DemoApp.ipa, built by Xcode from ios_app/DemoApp.m."""


def check(app):
    app.expect("backend=linux" in app.cmd("stats") and "bundleId=dev.apksim.DemoApp" in app.cmd("stats"), app.cmd("stats"))
    app.wait_text("Count: 0")
    for n in range(1, 4):
        app.tap_text("Increment")
        app.wait_text(f"Count: {n}")
    app.wait_text("Status: Tapped 3x in Linux")
    app.shot("counted")
    app.tap_text("Toggle Theme")
    app.wait_text("Theme: Light")
    app.tap_text("Reset")
    app.wait_text("Count: 0")
