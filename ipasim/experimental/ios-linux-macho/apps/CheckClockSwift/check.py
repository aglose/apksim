"""The date that a test chooses, for Swift and SwiftUI: Date, the calendar, Text and TimelineView. CheckClock has the rest."""
import re
import time

ARGS = ["--clock", "freeze 2026-03-14T09:26:53.250Z", "--timezone", "UTC"]
FROZEN = 1773480413250


def lines(app, after, word, count):
    return app.wait_for(f"{count} lines of {word}", lambda: (lambda s: s if len(s) >= count else None)([s for s in app.log[after:] if s.startswith(word)]))


def shows(app, *texts):
    for t in texts:
        app.wait_text(t)


def check(app):
    at = ("timeline 0", "minute 0", "animation 0", "0:00", "2 hours", "10:00", "heard 0", "published 0")  # a quarter of a second has passed
    shows(app, *at)
    app.expect(app.find(re.compile(r"Mar 14, 2026.*9:26")), "the date in a text")
    after = len(app.log)
    app.tap_text("Read")
    dates = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", lines(app, after, "READ", 1)[0])}
    app.expect(len(dates) == 7 and set(dates.values()) == {FROZEN}, f"{dates}")
    app.expect(lines(app, after, "ALSO", 1) == ["ALSO clock=9:26:53 today=true iso=2026-03-14T09:26:53Z"], app.tail(5))
    first = app.screenshot()
    time.sleep(1.5)
    app.expect(app.screenshot() == first, "nothing moves while the date stands")

    after = len(app.log)
    app.tap_text("Wait")
    took = lines(app, after, "TOOK", 4)
    app.expect(sorted(took) == ["TOOK after", "TOOK animation", "TOOK sleep true true", "TOOK timer"], f"{took}")

    app.relaunch()
    shows(app, *at)
    app.expect(app.screenshot() == first, "two launches at one frozen date give the same picture")
    app.shot("frozen")

    after = len(app.log)
    app.tap_text("Arm")
    app.cmd("clock advance 59s")
    shows(app, "timeline 59", "minute 1", "animation 59", "0:59", "9:01", "published 0")
    app.expect(not [s for s in app.log[after:] if s.startswith("FIRED")], app.tail(5))
    app.cmd("clock advance 2s")
    shows(app, "timeline 61", "minute 1", "animation 61", "1:01", "8:59", "published 1")
    lines(app, after, "FIRED", 2)
    time.sleep(0.3)
    app.expect(sorted(s for s in app.log[after:] if s.startswith("FIRED")) == ["FIRED timer", "FIRED wall"], app.tail(5))
    # A year at once, and back: neither takes long, and all follow.
    app.cmd("clock freeze 2027-03-14T09:26:53Z")
    shows(app, "timeline 31,536,000", re.compile("^animation 31,53(5,999|6,000)$"), "0:00", "heard 1")
    app.expect(app.find(re.compile("^1 year")), "the words of a year")
    app.cmd("clock freeze 2026-03-14T09:26:53.250Z")
    shows(app, *at[:6], "heard 2")
    # And it goes on.
    app.cmd("clock run")
    app.wait_text(re.compile("^timeline [3-9]$"))
    app.cmd("clock freeze")
