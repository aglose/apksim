"""SwiftUI's controls: what each changes in the app, by touches and keys."""
import re
import time


GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def shows(app, part):
    """In a text that says more."""
    return app.wait_text(re.compile(re.escape(part)))


def enter(app):
    app.cmd("key ENTER")
    app.settle()


def page(app, name, text):
    app.tap_text(name)
    app.wait_text(text)
    app.settle()


def check(app):
    for f in PAGES:
        f(app)
    mine = [g for g in app.gaps() if "accessibility" not in g and re.search(r"SwiftUI .*(Toggle|Picker|Slider|Stepper|Field|Editor|ocus|Menu|Gauge|Progress|Link|Group|Label|Button|ubmit|keyboard)", g)]
    app.expect(not mine, f"no gap of the controls: {mine}")


def fields(app):
    app.wait_text("name  secret  count 7 price 2.5")
    app.shot("fields")
    app.tap_text("Name")
    shows(app, "log began")
    app.type("Ann")
    shows(app, "name Ann")
    enter(app)
    shows(app, "log ended")
    app.tap_text("Secret")
    app.type("pw1")
    shows(app, "secret pw1")
    app.tap_text("Many lines")
    app.type("one")
    enter(app)
    app.type("two")
    shows(app, "lines 2")
    app.tap_text("Upper")
    app.type("abcdef")
    shows(app, "upper ABCD")
    app.shot("fields-typed")
    app.tap_text("Clear")
    shows(app, "name  secret pw1")


def focus(app):
    page(app, "Focus", "focus none alone false sent 0")
    app.tap_text("First")
    shows(app, "focus first")
    app.type("a")
    enter(app)
    shows(app, "focus second")
    app.type("b")
    enter(app)
    app.wait_text("focus none alone false sent 1")
    app.tap_text("To new")
    shows(app, "focus third")
    app.type("c")
    app.wait_text("c")
    app.tap_text("Alone on")
    shows(app, "focus none alone true")
    app.tap_text("None")
    shows(app, "focus none alone false")


def slide(app, name, a, b):
    x1, y1, x2, y2 = app.wait_text(name).rect
    y, w = (y1 + y2) // 2, x2 - x1
    app.cmd(f"swipe {x1 + int(w * a)} {y} {x1 + int(w * b)} {y} 400")
    app.settle()


def values(app):
    page(app, "Values", "wifi false bold false")
    app.shot("values")
    app.tap_text("Wifi")
    app.wait_text("wifi true bold false")
    app.tap_text("Bold")
    app.wait_text("wifi true bold true")
    app.tap_text("Boxed")
    app.wait_text("wifi false bold true")
    app.tap_text("Off limits")
    app.settle()
    app.wait_text("wifi false bold true")
    slide(app, "Level", 0.5, 0.9)
    shows(app, "edits 2")
    app.expect(not app.find(re.compile("level 0.50")), "the slider moved")
    slide(app, "Steps", 0.3, 0.62)
    shows(app, "steps 6")
    for text in ("25% completed", "1 of 4", "around"):
        app.wait_text(text)
    app.tap_text("More")
    app.wait_text("75 percent")
    for text in ("75% completed", "3 of 4"):
        app.wait_text(text)
    app.wait_text("ring 0.75")
    app.shot("values-changed")


def choices(app):
    page(app, "Choices", "fruit apple size 1 maybe -1 wheel b name pear")
    app.shot("choices")
    app.tap_text("Apple")
    app.wait_text("Plum")
    app.settle()
    app.shot("choices-menu")
    app.tap_text("Plum")
    shows(app, "fruit plum")
    app.tap_text("L")
    shows(app, "size 2")
    app.tap_text("Nothing")
    app.wait_text("Number 3")
    app.settle()
    app.tap_text("Number 3")
    shows(app, "maybe 3")
    app.tap_text("id pear")
    app.wait_text("id apple")
    app.settle()
    app.tap_text("id apple")
    shows(app, "name apple")
    app.tap_text("Add XL")
    shows(app, "size 3")
    app.wait_text("XL")


def hold(app, text):
    """A long press."""
    x1, y1, x2, y2 = app.wait_text(text).rect
    app.cmd(f"touch down {(x1 + x2) // 2} {(y1 + y2) // 2}")
    time.sleep(1.2)
    app.cmd(f"touch up {(x1 + x2) // 2} {(y1 + y2) // 2}")
    app.settle()


def choose(app, menu, item, log):
    if menu:
        app.tap_text(menu)
    app.wait_text(item)
    app.settle()
    app.tap_text(item)
    shows(app, log)
    app.settle()


def menus(app):
    page(app, "Menus", "log none sort date bold false")
    app.shot("menus")
    choose(app, "Actions", "Copy", "log copied")
    choose(app, "Actions", "Bold", "bold true")
    choose(app, "Actions", "By name", "sort name")
    app.tap_text("Actions")
    app.wait_text("Deeper")
    app.settle()
    app.shot("menus-open")
    app.tap_text("Deeper")
    app.wait_text("Inner")
    app.settle()
    app.tap_text("Inner")
    shows(app, "log inner")
    app.tap_text("Show extra")
    choose(app, "Actions", "Extra", "log extra")
    app.tap_text("Primary")
    shows(app, "log primary")
    hold(app, "Primary")
    choose(app, None, "Later", "log later")
    hold(app, "Hold me")
    choose(app, None, "Held", "log held")
    hold(app, "Copy me")
    app.wait_text("Copy")
    app.tap_text("Copy")
    app.expect("Copy me" in str(app.cmd("clipboard")), "a selectable text is copied")
    hold(app, "Not me")
    app.expect(not app.find("Copy"), "and one that is not is left alone")
    app.tap_text("Two")
    shows(app, "log two")
    app.tap_text("Site")
    shows(app, "log /a")
    app.tap_text("Fill")
    app.tap_text("Paste")
    shows(app, "log pasted words")
    app.tap_text("Rename")
    shows(app, "log renamed")
    app.tap_text("Share it")  # it has a subject, which the sheet takes by its key
    app.wait_text("shared words")
    app.settle()
    app.tap_text("Close")
    app.settle()
    app.no_text("shared words", 1)


def styles(app):
    page(app, "Styles", "log none")
    app.shot("styles")
    for name in ("Plain", "Borderless", "Bordered", "Prominent", "Own"):
        app.tap_text(name)
        app.wait_text("log " + name.lower())
    app.tap_text("Delete")
    app.wait_text("log deleted")
    app.tap_text("trigger")
    app.wait_text("log once")
    app.tap_text("Off")
    app.settle()
    app.wait_text("log once")
    app.tap_text("Edit")
    app.wait_text("editing")
    app.wait_text("Done")


def dates(app):
    page(app, "Dates", "day 2010-01-01")
    app.shot("dates")
    app.tap_text("Paint")
    app.wait_text("Red")
    app.settle()
    app.shot("dates-color")
    app.tap_text("Close")
    app.wait_text("chosen 0")
    app.settle()
    days = [n for n in app.nodes() if "15" in (n.text, n.desc)]
    app.tap_node(days[-1])
    app.wait_text("chosen 1")
    app.tap_node(days[-1])
    app.wait_text("chosen 0")
    app.tap_node(days[0])
    app.wait_text("day 2010-01-15")
    app.settle()


def groups(app):
    page(app, "Groups", "1.2")
    app.shot("groups")
    app.no_text("hidden text")
    app.tap_text("Details")
    app.wait_text("hidden text")
    app.tap_text("Toggle bound")
    app.wait_text("bound text")
    app.shot("groups-open")


PAGES = (fields, focus, values, choices, menus, styles, dates, groups)
