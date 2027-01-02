"""Diary: the Health store's harder cases (main.m), its file over restarts and damage, and --health before the app has asked for anything.
Each part is looked at whether or not those before it are right."""
import datetime
import re
import struct


# The app is where it is noon now, as of the start of the whole run: no day ends before this check does, whatever the time.
NOON = datetime.datetime.now(datetime.timezone.utc)
AHEAD = 12 - NOON.hour
MIDNIGHT = NOON.replace(hour=0, minute=0, second=0, microsecond=0) - datetime.timedelta(hours=AHEAD)


def around_midnight(*minutes):
    return " ".join((MIDNIGHT + datetime.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%SZ") for m in minutes)


ARGS = ["--health", "grant; set biologicalSex 1; add StepCount 100 count " + around_midnight(-600, -599), "--timezone", f"Etc/GMT{-AHEAD:+d}" if AHEAD else "UTC"]


def check(app):
    wrong = []

    def expect(ok, what):
        if not ok:
            wrong.append(str(what))

    def said(button, pattern, name=None):
        app.tap_text(button)
        text = app.wait_text(re.compile(pattern)).text
        return text

    def add(command, text):
        app.cmd(command)
        app.settle()
        node = app.find(re.compile("kcal$"))
        expect(node and node.text == text, f"{command}: {node and node.text}, not {text}")

    expect(app.find("Began allowed"), "--health grant had no effect before the first query")
    status = app.cmd("health status")
    expect("StepCount=1" in status, f"--health did not come before `health status`: {status}")
    app.cmd("health set biologicalSex 2")
    for name in ("Correlations", "Versions", "Values", "Papers"):
        text = said(name, f"^{name} (right|wrong)")
        expect(text.endswith("right"), text)

    # In a run only what is of its time counts.
    said("Start", "^Running$")
    add("health energy 12", "12 kcal")
    app.cmd("health add ActiveEnergyBurned 500 kcal -86400")
    said("Pause", "^Paused$")
    app.cmd("health energy 100")
    said("Resume", "^Running again$")
    add("health energy 8", "20 kcal")
    text = said("Finish", "^Saved")
    expect(text == "Saved 20 kcal", text)

    log = next(app.data.rglob("health.log"))
    # An anchor taken after samples were only given to a workout holds over a restart, and over one that writes the file anew.
    # So does one that was taken before the plate of a meal was replaced.
    for damage in (b"", struct.pack(">I", 1 << 20) + b"cut short", b""):
        said("Remember", "^Remembered$")
        app.quit()
        with log.open("ab") as f:
            f.write(damage)
        app.launch()
        app.cmd("health energy 5")
        text = said("News", "^New: ")
        expect(text == "New: 5, plate 630", f"{text}, not New: 5, plate 630, with {len(damage)} bytes more in the file")

    # A sample on both sides of midnight changes two days.
    said("Watch days", "^Watching$")
    app.cmd("health add StepCount 600 count " + around_midnight(-5, 5))
    app.settle()
    text = app.wait_text(re.compile(r"^-1: ")).text
    expect(text == "-1: 400, 0: 300", text)

    # A record that says what nobody knows is left out, and the rest is there.
    before = app.cmd("health status")
    expect(" Workout=" in f" {before}", before)
    app.quit()
    data = log.read_bytes()
    name = b"HKQuantityTypeIdentifierBodyMass"
    expect(name in data, "the log has the weight")
    log.write_bytes(data.replace(name, b"HKQuantityTypeIdentifierBodyMars") + struct.pack(">I", 3) + b"abc")
    start = len(app.log)
    try:
        app.launch()
        after = app.cmd("health status")
        expect(after == before.replace("BodyMass=1 ", ""), f"{before} became {after}")
    except AssertionError as e:
        wrong.append("a damaged log: " + str(e)[:400])
        log.unlink()
        app.launch()
    else:
        warning = re.compile(r"HealthKit: record \d+ of the store cannot be read and is left out:")
        try:
            app.wait_for("the damaged record warning", lambda: any(warning.search(line) for line in app.log[start:]))
        except AssertionError as e:
            wrong.append(str(e)[:400])

    # Nobody is asked about a correlation itself.
    app.cmd("permission reset health")
    app.tap_text("Ask")
    app.tap_text("Turn On All")
    app.tap_text("Allow")
    app.wait_text("Pressure saved")
    text = said("Delete pressure", "eleted")
    expect(text == "Deleted 1", text)
    app.expect(not wrong, "\n".join(wrong))

\n