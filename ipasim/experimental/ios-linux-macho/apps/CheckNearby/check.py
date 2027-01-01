"""Bonjour between two apps of one machine: NWBrowser, NWListener.service, NetService and its browser, and the question about the local network."""
import signal
import tempfile

from apptest import App

state = tempfile.TemporaryDirectory(prefix="checknearby-")  # services are found by the runners of one state folder
ARGS = ["--state", state.name]
SECONDS = 120


def check(app):
    app.tap_text("Browse unlisted")
    app.wait_text("browser: failed(-65555: NoAuth)")
    app.tap_text("Browse")
    app.wait_text("“Nearby” Would Like to Find and Connect to Devices on Your Local Network")
    app.wait_text("To find the other one")
    app.shot("question")
    app.tap_text("Don’t Allow")
    app.wait_text("browser: waiting(-65570: PolicyDenied)")
    app.tap_text("Old browse")
    app.wait_text("old near: not -65570")
    app.cmd("permission grant local-network")
    app.tap_text("Browse")
    app.wait_text("browser: ready")
    app.tap_text("Old browse")
    app.tap_text("Connect")
    app.wait_text("answer: nobody there")
    other = App(app.ipa, "other", [*ARGS, "--permissions", "allow"])
    stranger = App(app.ipa, "stranger", ["--permissions", "allow"])  # of another state folder
    try:
        stranger.tap_text("Advertise")
        stranger.wait_text("registered: Desk")
        other.tap_text("Advertise")
        other.wait_text("registered: Desk")
        app.wait_text("near: Desk _apxtest._tcp local. red | added")
        app.tap_text("Inspect TXT")
        app.wait_text("record: red")
        app.cmd("permission deny local-network")
        app.tap_text("Inspect TXT")
        app.wait_text("record: none")
        app.cmd("permission grant local-network")
        app.tap_text("Connect")
        app.wait_text("answer: hello neighbour")
        other.tap_text("Repaint")
        app.wait_text("near: Desk _apxtest._tcp local. blue | changed")
        app.tap_text("Inspect TXT")
        app.wait_text("record: blue")
        app.tap_text("Advertise")  # the name is taken, and one finds oneself
        app.wait_text("registered: Desk (2)")
        app.wait_text("near: Desk (2) _apxtest._tcp local. red, Desk _apxtest._tcp local. blue | added")
        app.shot("found")
        app.tap_text("Stop")
        app.wait_text("withdrawn: Desk (2)")
        app.wait_text("near: Desk _apxtest._tcp local. blue | removed")
        other.tap_text("Old publish")
        other.wait_text("old: published Lamp true")
        app.wait_text("resolved: Lamp _apxold._tcp. local. 1 v")
        app.wait_text("light: lit")
        other.tap_text("Old stop")
        other.wait_text("old: stopped")
        app.wait_text("old near: nobody")
        other.proc.send_signal(signal.SIGKILL)  # nothing says goodbye
        app.wait_text("near:  | removed")
        app.tap_text("Inspect TXT")
        app.wait_text("record: none")
    finally:
        other.close()
        stranger.close()
