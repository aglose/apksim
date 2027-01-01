import datetime
import time

# Keep the 100-second sample wholly in yesterday, even when the test starts just before midnight UTC.
offset = datetime.datetime.now(datetime.timezone.utc).hour - 12  # Etc/GMT signs are west of UTC
ARGS = ["--timezone", f"Etc/GMT{offset:+d}" if offset else "UTC",
        "--health", "set biologicalSex 1; set dateOfBirth 1990-04-05; add StepCount 1200 count -86400 -86300; "
                    "add SleepAnalysis 3 -30900 -14700"]


def check(app):
    # Water is not allowed at first.
    app.tap_text("Connect Health")
    app.wait_text("Turn On All")
    app.shot("sheet")
    app.tap_text("Don’t Allow")
    app.wait_text("Water not allowed")
    app.tap_text("Drink a glass")
    app.wait_text("Not saved: denied")
    app.expect(app.cmd("health status").startswith("auth=ask SleepAnalysis=1 StepCount=1"), app.cmd("health status"))

    app.cmd("permission reset health")
    app.relaunch()  # its queries began without the right to read
    app.tap_text("Connect Health")
    app.tap_text("Turn On All")
    app.wait_text("Turn Off All")
    app.tap_text("Allow")
    app.wait_text("Connected")
    app.wait_text("0 1200 0")
    app.cmd("health steps 345")
    app.wait_text("0 1200 345")
    app.wait_text("4.5 h")
    app.cmd("health heart-rate 61")
    app.wait_text("61 from Health")
    app.cmd("health heart-rate 64")
    app.wait_text("64 from Health")
    app.tap_text("Drink a glass")
    app.wait_text("250 ml")
    app.tap_text("Drink a glass")
    app.wait_text("500 ml")
    app.tap_text("Undo glass")
    app.wait_text("250 ml")
    app.shot("day")

    app.cmd("swipe 400 1300 400 500 300")
    app.settle()
    app.tap_text("Run")
    app.wait_text("Running")
    app.cmd("health energy 12")
    app.cmd("health heart-rate 120")
    app.wait_text("12 kcal, 120 bpm")
    app.tap_text("Pause")
    app.wait_text("Paused")
    time.sleep(0.7)
    app.tap_text("Go on")
    app.wait_text("Running")
    app.cmd("health energy 8")
    app.wait_text("20 kcal, 120 bpm")
    app.tap_text("Finish")
    app.wait_text("Saved 20 kcal, 1 pause, 5 points")
    app.wait_text("Ended")
    app.shot("workout")

    app.cmd("swipe 400 1300 400 300 300")
    app.settle()
    app.tap_text("Check values")
    app.wait_text("All values right")
    app.expect(app.raw("health add Nonsense 1").startswith("error: no quantity or category type"), "a type that is not there")
    app.expect(app.raw("health add HeartRate 1 kg").startswith("error"), "a unit that does not fit")

    # What was saved is there after a restart, and so are the answers.
    before = app.cmd("health status")
    app.relaunch()
    app.expect(app.cmd("health status").split()[1:] == before.split()[1:], (before, app.cmd("health status")))
    app.tap_text("Connect Health")
    app.wait_text("Connected")
    app.wait_text("250 ml")
