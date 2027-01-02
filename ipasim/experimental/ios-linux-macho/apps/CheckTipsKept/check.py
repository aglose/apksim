"""Birds: TipKit's datastore in a folder of the app's: private tips, one new tip a day, the time on the screen, and a reset."""
import json
import time


def check(app):
    wrong = []

    def expect(ok, what):
        if not ok:
            wrong.append(str(what))

    def tips():
        app.settle()
        return [t for t in ("Where they nest", "What the eggs look like") if app.find(t)]

    def feeder():
        return json.loads((app.data / "Documents/Tips/.tipkit.json").read_text())["tips"].get("FeederTip", {}).get("seconds", 0)

    # Both may be shown, and one is.
    app.wait_text("Heard 0")
    app.wait_text("Where they nest")
    expect(tips() == ["Where they nest"], f"on the first day {tips()}")
    app.tap_text("Listen")
    app.wait_text("Heard 1")
    app.tap_text("Listen")
    app.wait_text("Heard 2")
    for _ in range(2):
        app.relaunch()
        expect(app.find("Heard 2"), "a parameter of a private type is not kept")
        expect(tips() == ["Where they nest"], f"after a launch {tips()}")

    # The time that a tip is on the screen is kept when the app is left, and does not go on meanwhile.
    app.tap_text("Feeder")
    app.wait_text("Keep the feeder full")
    time.sleep(1)
    app.cmd("home")
    first = feeder()
    expect(first >= 1, f"{first} s are kept when the app is left")
    time.sleep(5)
    back = time.time()
    app.cmd("resume")
    app.wait_text("Keep the feeder full")
    app.quit()
    more = time.time() - back
    expect(first < feeder() <= first + more, f"{first} s became {feeder()} s in {more} s")
    app.launch()

    # It is time that passed, whatever the date does: an hour more on the calendar is no hour on the screen (more than the 600 s it may have).
    kept, since = feeder(), time.monotonic()  # The tip is already on screen while tap_text waits for the app to settle.
    app.tap_text("Feeder")
    app.wait_text("Keep the feeder full")
    app.cmd("clock freeze")
    app.cmd("clock advance 1h")
    time.sleep(1)
    expect(app.find("Keep the feeder full"), "an hour more on the calendar has taken the tip away")
    app.cmd("home")
    spent, most = feeder() - kept, time.monotonic() - since
    expect(1 <= spent <= most, f"with the clock frozen and an hour ahead {spent} s were added in {most} s")
    app.cmd("clock real")
    app.cmd("resume")
    app.tap_text("Garden")

    app.tap_text("Forget next time")
    app.relaunch()
    expect(app.find("Heard 0"), "a reset before the app names its folder")
    expect(tips() == ["Where they nest"], f"after the reset {tips()}")
    app.expect(not wrong, "\n".join(wrong))
