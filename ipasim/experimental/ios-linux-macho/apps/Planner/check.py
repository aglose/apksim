"""Planner: a collection view with its own layout, calendar arithmetic, local notifications, tabs, swipe gestures.

All dates are in New York: the clocks go forward on 2026-03-08 and back on 2026-11-01.
"""
import datetime
import plistlib
import re
import zoneinfo

ARGS = ["--locale", "en_US", "--timezone", "America/New_York"]
TODAY = True
SHADE = (242, 242, 247)  # secondarySystemBackground, light


def times(start, end):
    """"9:00 AM – 10:00 AM", with whatever space iOS puts before AM."""
    return re.compile("^" + " – ".join(re.escape(t).replace(r"\ ", r"\s") for t in (start, end)) + "$")


def day(app, text):
    return next((n for n in app.nodes() if n.desc.startswith(text)), None)


def show_month_day(app, date):
    app.cmd(f"open planner://day/{date}")
    app.settle()


def add_event(app, title, repeat=None, reminder=None):
    app.tap_text("Add")
    app.wait_text("New Event")
    app.tap_text("Title")
    app.type(title)
    app.cmd("key ENTER")
    for row, choice in (("Repeat", repeat), ("Reminder", reminder)):
        if choice:
            app.tap_text(row)
            app.tap_text(choice)
            app.wait_text("New Event")
            app.wait_text(choice)
    return app


def month_grid(app):
    today = datetime.datetime.now(zoneinfo.ZoneInfo("America/New_York"))
    app.wait_text(f"{today:%B %Y}")
    app.expect(day(app, f"{today:%A, %B} {today.day}, {today.year}"), "today is not in the grid")
    app.shot("1-today")

    show_month_day(app, "2026-12-31")
    app.wait_text("December 2026")
    app.wait_text("No Events")
    app.shot("2-december")
    cells = [n for n in app.nodes() if re.match(r"\w+day, \w+ \d+, 20\d\d", n.desc)]
    cells.sort(key=lambda n: (n.rect[1], n.rect[0]))
    app.expect(len(cells) == 42, f"{len(cells)} days in the grid")
    app.expect(cells[0].desc == "Sunday, November 29, 2026" and cells[-1].desc == "Saturday, January 9, 2027",
               f"the grid is from {cells[0].desc} to {cells[-1].desc}")
    app.expect(all(cells[i].rect[0] == cells[i % 7].rect[0] and cells[i].rect[1] == cells[i // 7 * 7].rect[1] for i in range(42)),
               "the days are not in seven columns")
    # The weekend's columns have a tint behind them, which lies below the cells.
    friday, saturday = day(app, "Friday, December 25, 2026").rect, day(app, "Saturday, December 26, 2026").rect
    app.expect(app.pixel((saturday[0] + saturday[2]) // 2, saturday[3] - 4) == SHADE, "no tint behind Saturday")
    app.expect(app.pixel((friday[0] + friday[2]) // 2, friday[3] - 4) == (255, 255, 255), "a tint behind Friday")

    # A swipe turns the page; a day of another month turns it too.
    left, y, right = cells[0].rect[0] + 60, cells[21].rect[1], cells[6].rect[2] - 60
    app.cmd(f"swipe {right} {y} {left} {y} 150")
    app.wait_text("January 2027")
    app.settle()  # while the page turns the grid takes no touches: the animation does not allow user interaction
    app.cmd(f"swipe {left} {y} {right} {y} 150")
    app.wait_text("December 2026")
    app.settle()
    app.tap_node(day(app, "Friday, January 1, 2027"))
    app.wait_text("January 2027")


def repeating(app):
    show_month_day(app, "2026-01-31")
    add_event(app, "Rent due", repeat="Every Month")
    app.wait_text("1 hour")
    app.tap_text("Increment")
    app.wait_text("1 hour, 15 minutes")
    app.shot("3-editor")
    app.tap_text("Add")
    app.wait_text("Rent due")
    app.wait_text(times("9:00 AM", "10:15 AM"))
    app.wait_for("the day's label", lambda: day(app, "Saturday, January 31, 2026, 1 event"))
    app.shot("4-event")
    # Monthly from the 31st: the last day of a shorter month, and the 31st again after it.
    for date, there in (("2026-02-28", True), ("2026-03-28", False), ("2026-03-31", True), ("2026-04-30", True), ("2025-12-31", False)):
        show_month_day(app, date)
        app.wait_text("Rent due" if there else "No Events")

    events = plistlib.loads(next(app.data.rglob("events.plist")).read_bytes())
    app.expect(len(events) == 1 and events[0]["title"] == "Rent due" and events[0]["repeat"] == 3, f"the file has {events}")
    app.expect(events[0]["start"] == datetime.datetime(2026, 1, 31, 14, 0), "9:00 in New York is 14:00 UTC in January")


def go_to(app, date, title):
    app.tap_text("Go to…")
    app.wait_text("Go to Date")
    app.type(date)
    app.tap_text("OK")
    app.wait_text(title)


def quick_add(app, date, text):
    app.tap_node(app.wait_for(f"the button for {date}", lambda: day(app, "Add to " + date)))
    app.wait_text("New Event")
    app.type(text)
    app.tap_text("OK")
    app.no_text("New Event")


def weeks(app):
    show_month_day(app, "2026-03-06")
    add_event(app, "Stand-up", repeat="Every Day").tap_text("Add")
    app.wait_text("Stand-up")

    app.tap_text("Week")
    go_to(app, "2026-03-08", "Week 11, 2026")
    app.wait_text("Mar 8 – Mar 14")
    app.wait_text("23-hour day")
    # Daily at nine stays at nine when the clocks change, though that is 23 hours later.
    nine = times("9:00 AM", "10:00 AM")
    app.expect(sum(1 for n in app.nodes() if nine.search(n.text)) == 7, "a daily event at nine on seven days")
    # An hour is an hour: from 1:30 it ends at 3:30, because there is no 2:30.
    quick_add(app, "Sunday, March 8", "Night bus 1:30 1h")
    app.wait_text("Night bus")
    app.wait_text(times("1:30 AM", "3:30 AM"))
    app.shot("5-spring")

    width = int(app.cmd("display").split("x")[0])
    y = app.wait_text("Tuesday, March 10").rect[1]
    app.cmd(f"swipe {width * 3 // 4} {y} {width // 4} {y} 150")
    app.wait_text("Week 12, 2026")
    app.no_text("23-hour day")
    app.cmd(f"swipe {width // 4} {y} {width * 3 // 4} {y} 150")
    app.wait_text("Week 11, 2026")

    go_to(app, "2026-11-01", "Week 45, 2026")
    app.wait_text("25-hour day")
    quick_add(app, "Sunday, November 1", "Night shift 0:30 2h")
    app.wait_text(times("12:30 AM", "1:30 AM"))

    # New Year: the week of December 31 is the first of the next year.
    go_to(app, "2026-12-31", "Week 1, 2027")
    app.wait_text("Dec 27 – Jan 2")
    quick_add(app, "Friday, January 1", "Holiday")
    app.wait_text("All day")
    app.shot("6-new-year")
    app.cmd(f"swipe {width // 4} {y} {width * 3 // 4} {y} 150")
    app.wait_text("Week 52, 2026")

    app.tap_text("Month")
    show_month_day(app, "2026-03-06")
    app.tap_text("Stand-up")
    app.wait_text("Edit Event")
    app.tap_text("Delete Event")
    app.wait_text("No Events")


def reminders(app):
    app.tap_text("Reminders")
    app.wait_text("No reminders are waiting.")

    soon = datetime.datetime.now(zoneinfo.ZoneInfo("America/New_York")).date() + datetime.timedelta(days=3)
    show_month_day(app, soon)
    add_event(app, "Dentist", reminder="1 hour before").tap_text("Add")
    app.wait_text(re.compile("Would Like to Send You Notifications"))
    app.shot("7-permission")
    app.tap_text("Allow")
    app.wait_text("Dentist")
    fires = re.compile(rf"^{soon:%b} {soon.day}, {soon.year}.*8:00\sAM$")
    app.tap_text("Reminders")
    app.wait_text("Dentist")
    app.wait_text(fires)
    app.wait_text("1")  # the tab's badge
    app.shot("8-reminders")

    app.relaunch()  # iOS keeps the requests, not the app
    app.wait_text("1")
    app.tap_text("Reminders")
    app.wait_text(fires)

    app.tap_text("Agenda")
    app.wait_text("Dentist")
    app.wait_text(re.compile(rf"^{soon:%a}, {soon:%b} {soon.day}, in 3 days$", re.I))
    app.shot("9-agenda")
    app.tap_text("Past")
    app.no_text("Dentist")
    app.wait_text(re.compile("ago$", re.I))  # the rent, at the end of the last month or two

    app.tap_text("Month")
    show_month_day(app, soon)
    app.tap_text("Dentist")
    app.tap_text("Delete Event")
    app.no_text("Dentist")
    app.tap_text("Reminders")
    app.wait_text("No reminders are waiting.")
    app.relaunch()
    app.tap_text("Agenda")
    app.wait_text(re.compile("ago$", re.I))  # it opens as it was left

    # Commands that come before the app asks count one by one, also after the app has ended.
    app.cmd("permission deny notifications")
    app.cmd("permission deny camera")
    app.relaunch()
    app.tap_text("Reminders")
    app.wait_text(re.compile("^Notifications are turned off"))


def check(app):
    month_grid(app)
    repeating(app)
    weeks(app)
    reminders(app)
    app.cmd("appearance dark")
    app.tap_text("Month")
    app.settle()
    app.shot("10-dark")
