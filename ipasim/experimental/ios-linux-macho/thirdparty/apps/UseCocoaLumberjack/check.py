"""CocoaLumberjack: levels, formatters, the console, the system's log and files that roll by size and on request; the files are read here."""
import re

ARGS = ["--timezone", "UTC"]


def check(app):
    def files():
        return sorted(app.data.rglob("Library/Caches/Logs/*.log"), key=lambda f: f.stat().st_mtime_ns)

    app.wait_text("Trials")
    app.tap_text("Log")
    app.wait_text("logged, 1 files, 3 lines")
    lines = files()[0].read_text().splitlines()
    app.expect([re.sub(r"^(\w) \d\d:\d\d:\d\d main:\d+ ", r"\1 ", s) for s in lines] ==
               ["E error 1", "W warning 1: disk of 81.2%", "I info 1 with ünïcode 🙂"], str(lines))
    app.expect(re.fullmatch(r"UseCocoaLumberjack \d{4}-\d\d-\d\d--\d\d-\d\d-\d\d-\d{3}\.log|dev\.apksim\.tests\.UseCocoaLumberjack .*\.log", files()[0].name), files()[0].name)
    app.wait_for("the console", lambda: any(re.search(r"\bE \d\d:\d\d:\d\d main:\d+ error 1", s) for s in app.log))
    app.wait_for("the system's log", lambda: any("info 1 with" in s for s in app.log))  # only DDOSLogger shows this level
    app.tap_text("Level")
    app.wait_text("level verbose")
    app.tap_text("Log")
    app.wait_text("logged, 1 files, 8 lines")
    app.shot("log")
    app.tap_text("Many")
    app.wait_text(re.compile(r"^many, [34] files, \d+ lines"))
    app.expect(all(f.stat().st_size < 40000 for f in files()), "rolled by size")
    app.tap_text("Roll")
    app.wait_text(re.compile(r"^rolled, 4 files, 1 lines"))
    app.expect("first line of a new file" in files()[-1].read_text() and len(files()) == 4, "a new file, and only four")
    app.tap_text("Trials")
    app.wait_text("tried")
    app.wait_text("All trials pass")
    app.relaunch()
    app.wait_text("Trials")
    app.tap_text("Log")
    app.wait_text(re.compile(r"^logged, 4 files, "))  # the newest file is taken up again
