"""Streaks: a habit tracker on Core Data. Imports, checks, draws, reminds, and still knows it all after a relaunch."""
ARGS = ["--locale", "en_US", "--timezone", "UTC"]
TODAY = True
GAPS = {"WidgetKit: reloadTimelines without a widget host"}


def middle(app, text):
    a, b, c, d = app.wait_text(text).rect
    return (a + c) // 2, (b + d) // 2


def starts(app):
    app.wait_text("No Habits")
    app.tap_text("Load Examples")
    app.wait_text("0 of 3 done")
    app.wait_text("20 days")
    app.tap_text("Check Read")
    app.wait_text("1 of 3 done")
    app.wait_text("21 days")
    app.tap_text("Check Stretch")
    app.wait_text("1 day")  # one, not "1 days"
    app.tap_text("Undo Stretch")
    app.wait_text("1 of 3 done")


def looks(app):
    app.tap_text("Read")
    app.wait_text("Last three weeks")
    app.wait_text("Checks per week (0, 7, 7, 7)")
    app.tap_text("today")
    app.wait_text("today (open)")
    app.wait_text("Checks per week (0, 7, 7, 6)")
    app.tap_text("today")
    x, y = middle(app, "Checks per week")
    blues = sum(n for (r, g, b), n in app.region(x + 180, y - 100, x + 340, y + 100).items() if b > 200 and r < 140)
    app.expect(blues > 5000, f"no bar for this week: {blues}")
    app.cmd("back")
    app.settle()


def adds(app):
    app.tap_text("New Habit")
    app.wait_text("Cancel")
    app.settle()
    app.tap_text("Name")
    app.type("Écrire")
    app.cmd("key ENTER")
    app.tap_text("Green")
    app.tap_text("Remind Me")
    app.wait_text("Time")
    app.tap_text("Save")
    app.wait_text("Allow")  # the question of the system
    app.tap_text("Allow")
    app.wait_text("0 days")
    app.wait_text("1 of 4 done")
    app.tap_text("Écrire")
    app.wait_for("the time of the reminder", lambda: any(n.text.replace("\u202f", " ") == "Next at 8:15 AM" for n in app.nodes()))


def reminds(app):
    app.tap_text("Remind Me Now")
    app.wait_text("Coming")
    app.cmd("back")
    app.settle()
    app.wait_text("Streaks")
    app.wait_text("Time for Écrire")  # over the app, for which its delegate asks
    app.settle()
    app.tap_text("Time for Écrire")
    app.wait_text("By week")  # and the tap opens what it is about
    app.cmd("back")
    app.settle()


def finds(app):
    app.tap_text("Search")
    app.type("ecr")  # without the accent
    app.no_text("Stretch")
    app.wait_text("Écrire")
    app.tap_text("Cancel")
    app.wait_text("Stretch")
    app.settle()
    x, y = middle(app, "Stretch")
    app.cmd(f"swipe 600 {y} 300 {y}")
    app.tap_text("Delete")
    app.no_text("Stretch")
    app.wait_text("1 of 3 done")


def widget(app):
    app.tap_text("Options")
    app.tap_text("Show Widget")
    app.wait_text("After midnight")
    texts = [n.text for n in app.nodes() if n.text.endswith((": 21", ": 0"))]
    app.expect(texts.count("Read: 21") == 2 and texts.count("Écrire: 0") == 2, f"not what the widget would show: {texts}")
    app.cmd("swipe 393 1080 393 1650")
    app.no_text("After midnight")


def remembers(app):
    app.tap_text("Options")
    app.tap_text("Sort by Name")
    app.settle()
    rows = lambda: [n.text for n in sorted(app.nodes(), key=lambda n: n.rect[1]) if n.text in ("Écrire", "Read")]
    app.wait_for("the order of the names", lambda: rows() == ["Écrire", "Read"])
    app.cmd("home")
    app.relaunch()
    app.wait_text("1 of 3 done")
    app.wait_text("21 days")
    app.wait_for("the order of the names", lambda: rows() == ["Écrire", "Read"])
    app.tap_text("Écrire")
    app.wait_for("the time of the reminder", lambda: any(n.text.replace("\u202f", " ") == "Next at 8:15 AM" for n in app.nodes()))


def check(app):
    for step in (starts, looks, adds, reminds, finds, widget, remembers):
        step(app)
