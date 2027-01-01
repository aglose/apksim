"""A Swift program without a screen: the standard library is loaded, prints, and the process ends by itself."""
EXITS = 0


def check(app):
    app.expect([s for s in app.log if s.endswith(("is 36", "is 41", "is 85"))] == ["Ada is 36", "Alan is 41", "Grace is 85"], app.tail())
    app.expect("DONE 3 people, 0 failed" in app.log, app.tail())
