"""A calendar view: its months are turned, its days carry decorations and are chosen one by one, together or by the week."""
import re


def cell(app, name):
    return app.wait_text(name)


def around(node):
    a, b, c, d = node.rect
    return a, b, c, d


def moved(app, text):
    app.wait_for(text, lambda: [s for s in app.log if text in s])
    app.settle()


def state(app):
    """The labels of what is chosen, and of what cannot be."""
    was = len(app.log)
    app.tap_text("state")
    m = app.wait_for("the state", lambda: next((m for s in app.log[was:] for m in [re.search("chosen <(.*)> off <(.*)>", s)] if m), None))
    return m[1].split("|"), m[2].split("|")


def has(colors, test):
    return sum(n for c, n in colors.items() if test(*c))


def check(app):
    app.wait_text("March 2024")
    app.settle()
    # March 2024 begins on a Friday: the 1st stands in the sixth column of the first row, the 3rd in the first of the second.
    first, third, tenth = (cell(app, f"{d}, March {n}").rect for d, n in (("Friday", 1), ("Sunday", 3), ("Sunday", 10)))
    width = first[2] - first[0]
    app.expect(abs(first[0] - third[0] - 5 * width) < 6 and first[1] < third[1] < tenth[1], f"places {first} {third} {tenth}")
    red = lambda r, g, b: r > 200 and g < 60 and b < 60  # noqa: E731
    app.expect(has(app.region(*around(cell(app, "Tuesday, March 5"))), red) > 100, "no red mark below the 5th")
    app.expect(not has(app.region(*around(cell(app, "Monday, March 4"))), red), "a mark below the 4th")
    app.wait_text("tea")
    green = lambda r, g, b: g > 200 and r < 60 and b < 60  # noqa: E731
    app.expect(not has(app.region(*around(cell(app, "Wednesday, March 6"))), green), "a star too early")
    app.tap_text("star")
    app.expect(has(app.region(*around(cell(app, "Wednesday, March 6"))), green) > 60, "no star after the decorations were loaded again")
    app.shot("march")

    # One day, given up when it is tapped again; the 15th cannot be chosen.
    app.tap_text("Wednesday, March 20")
    app.wait_text("day 2024-3-20 1")
    app.expect("Wednesday, March 20" in state(app)[0], "the 20th does not say that it is chosen")
    app.tap_node(cell(app, "Friday, March 15"))
    app.wait_text("day 2024-3-20 1")
    app.tap_text("Wednesday, March 20")
    app.wait_text("day none 1")
    app.tap_text("one")
    app.wait_text("now one")
    app.expect("Thursday, March 14" in state(app)[0], "the 14th, which the app chose, is not shown")

    # Months: a finger, the arrows, the app; from January to May.
    a, b, c, d = cell(app, "Wednesday, March 13").rect
    y = (b + d) // 2
    app.cmd(f"swipe 700 {y} 100 {y} 250")
    moved(app, "month 2024-4-0 after 2024-3-0")
    app.wait_text("April 2024")
    app.tap_text("Next Month")
    moved(app, "month 2024-5-0 after 2024-4-0")
    app.expect("Next Month" in state(app)[1], "there is a month after the last")
    app.cmd(f"swipe 700 {y} 100 {y} 250")
    app.settle()
    app.wait_text("May 2024")
    app.expect("Tuesday, May 21" in state(app)[1] and "Monday, May 20" not in state(app)[1], "the end of the range")
    app.tap_text("april")
    moved(app, "month 2024-4-0 after 2024-5-0")
    for month in ("March", "February", "January"):
        app.cmd(f"swipe 100 {y} 700 {y} 250")
        app.wait_text(f"{month} 2024")
        app.settle()
    app.expect("Previous Month" in state(app)[1], "there is a month before the first")
    app.expect("Tuesday, January 9" in state(app)[1], "the start of the range")

    # The wheels behind the title.
    app.tap_text("January 2024")
    app.no_text("Previous Month")
    app.shot("wheels")
    app.tap_text("March")
    app.wait_text("March 2024")
    app.tap_text("March 2024")
    app.wait_text("Previous Month")

    app.tap_text("many")
    app.wait_text("now many")
    app.tap_text("Tuesday, March 12")
    app.wait_text("days 4,12")
    app.tap_text("Saturday, March 23")
    app.wait_text("days 4,12,23")
    app.expect("Sunday, March 24" in state(app)[1], "a fourth day can be chosen")
    app.tap_text("Monday, March 4")
    app.tap_text("Tuesday, March 12")
    app.wait_text("days 4,23")
    app.shot("many")

    app.tap_text("weeks")
    app.wait_text("now weeks")
    app.tap_text("Thursday, March 14")
    app.wait_text("week 11 of 2024")
    for name, chosen in (("Saturday, March 9", 0), ("Sunday, March 10", 1), ("Saturday, March 16", 1), ("Sunday, March 17", 0)):
        app.expect((name in state(app)[0]) == bool(chosen), f"{name}: chosen should be {chosen}")
    app.shot("weeks")
