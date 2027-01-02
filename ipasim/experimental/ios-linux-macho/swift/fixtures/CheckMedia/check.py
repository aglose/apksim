"""AVFoundation's Swift side, and VideoPlayer with its controls."""
GAPS = {'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)'}


def check(app):
    app.wait_for("the checks", lambda: [s for s in app.log if s.strip() == "DONE"], 40)
    said = [s.strip() for s in app.log]
    app.expect(not [s for s in said if s.startswith("FAIL")], "; ".join(s for s in said if s.startswith("FAIL")))
    app.expect(sum(s.startswith("ok ") for s in said) == 24, f"{sum(s.startswith('ok ') for s in said)} checks, not 24")
    app.wait_text("over the film")
    app.wait_text("0:00")
    app.expect(not app.find("Close"), "there is nothing to close in a view")
    app.shot("1-player")
    app.tap_text("Play")
    app.wait_text("Pause")
    app.settle()
    app.tap_text("Pause")
    app.wait_text("Play")
    app.cmd("media seek 2")
    app.wait_text("0:02")
    app.wait_text("-0:01")
    app.tap_text("Mute")
    app.wait_text("Unmute")
    app.tap_text("Remove")
    app.wait_text("no film")
