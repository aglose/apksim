import pathlib

from apptest import App

GAPS = {"NSXPCConnection: there is no other process to connect to"}


def result(app, launch):
    lines = app.wait_for("the result", lambda: [s for s in app.log if s.endswith(" failed")][launch:])
    app.expect(lines[0].endswith(" 0 failed"), "\n".join([s for s in app.log if s.startswith("FAIL")] + lines))


def check(app):
    result(app, 0)
    app.relaunch("--locale", "de_DE")  # the same data: the app finds its marker and checks what the first launch left
    result(app, 1)
    import_defaults(app)
    versions(app)


def versions(app):
    """--ios-version: what the app is told, and what is refused."""
    app.env["CHECK_IOS_VERSION"] = "26.1"
    before = sum(s.endswith(" failed") for s in app.log)
    app.relaunch("--ios-version", "26.1")
    result(app, before)
    for version, why in ("14.0", "the app is made for iOS 15.0"), ("26", "wants a version"), ("26.0x", "wants a version"), ("-1.0", "wants a version"), ("26.-1", "wants a version"):
        other = App(app.ipa, args=["--ios-version", version], exits=True)
        try:
            other.wait_exit(2, 30)
            app.expect(any(why in s for s in other.log), f"--ios-version {version}: {other.tail()}")
        finally:
            other.close()


def import_defaults(app):
    """import-data replaces what the app has in memory of its files too, also when it was not saved yet or a thread saves it meanwhile."""
    archive = pathlib.Path(app.tmp.name) / "data.zip"
    app.cmd("permission grant notifications")
    app.cmd("permission deny camera")
    app.cmd("open check://mark/imported")
    app.cmd(f"export-data {archive}")
    for how in 3 * ["set"] + 40 * ["save"]:  # the thread has to be at the file in a short moment
        app.cmd(f"open check://{how}/replaced")
        app.cmd("permission grant camera")
        app.cmd(f"import-data {archive}")
        app.cmd("open check://show")
        app.wait_text("mark imported, cookie imported, secret imported, reminder imported, camera 2")
