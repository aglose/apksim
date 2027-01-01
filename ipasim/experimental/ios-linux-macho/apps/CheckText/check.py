"""CheckText: the text view, the pickers and the old alerts."""
import re
import time

ARGS = ["--locale", "en_US", "--timezone", "Europe/Paris"]


def node(app, identifier):
    return next((n for n in app.nodes() if n.id == identifier), None)


def events(app, wanted):
    app.wait_for(f"the callbacks {wanted!r}", lambda: node(app, "events") and node(app, "events").text == wanted)
    app.tap_node(node(app, "events"))


def units(app):
    app.tap_text("Unit")
    done = app.wait_text(re.compile(r"\d+ passed, \d+ failed"), 30).text
    app.expect(done.endswith(" 0 failed") and int(done.split()[0]) > 100,
               done + "\n" + "\n".join(line for line in app.log if "FAIL" in line))


def editor(app):
    app.tap_text("Editor")
    app.tap_node(node(app, "editor"))
    events(app, "should-begin | began")
    app.type("hi")
    events(app, "{0,0}h | at 1,0 | changed | {1,0}i | at 2,0 | changed")
    app.cmd("key ENTER")
    events(app, "{2,0}return | at 3,0 | changed")
    app.type("#")  # refused
    events(app, "{3,0}#")
    app.type("there you are")
    app.tap_node(node(app, "events"))
    app.cmd("key DEL")
    events(app, "{15,1} | at 15,0 | changed")
    app.shot("editor")
    app.cmd("key a ctrl")
    events(app, "at 0,15")
    app.cmd("key c ctrl")
    app.expect(app.cmd("clipboard") == "hi there you ar", app.cmd("clipboard"))
    app.shot("selected")
    app.type("x")
    events(app, "{0,15}x | at 1,0 | changed")
    app.cmd("key v ctrl")
    app.expect(node(app, "editor").text == "xhi\\nthere you ar", node(app, "editor").text)
    app.cmd("key z ctrl")
    app.cmd("key z ctrl")
    app.wait_for("undo", lambda: node(app, "editor").text != "xhi\\nthere you ar")
    app.tap_node(node(app, "events"))
    app.tap_text("Done")
    events(app, "ended")


def composer(app):
    app.tap_text("Composer")
    box = node(app, "composer").rect
    app.expect(box[3] - box[1] in range(70, 76), f"one line is {box}")
    app.tap_node(node(app, "composer"))
    lifted = node(app, "composer").rect
    app.expect(lifted[1] < box[1] - 300, f"above the keyboard: {lifted}, was {box}")
    app.type("a message that takes more than one line")
    high = node(app, "composer").rect
    app.expect(high[3] == lifted[3] and high[1] < lifted[1] - 36, f"it grows upwards: {high}")
    app.shot("composer")
    app.tap_node(node(app, "events"))
    app.cmd("key ENTER")
    app.settle()
    app.expect("send a message that takes more than one line" in node(app, "events").text, node(app, "events").text)
    app.expect(node(app, "composer").rect == lifted, f"small again: {node(app, 'composer').rect}")
    app.cmd("key ESCAPE")


def docked(app):
    """An accessory view of the controller, with a text view in it."""
    app.tap_text("Dock")
    app.wait_for("the dock", lambda: node(app, "dock"))
    app.settle()
    width, height = map(int, re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())
    rest, text = node(app, "dock").rect, node(app, "docked").rect
    app.expect(rest[3] == height and rest[3] - text[3] > 16, f"down to the edge, its text above the home indicator: {rest}, {text}")
    app.tap_node(node(app, "docked"))
    app.settle()
    up, text = node(app, "dock").rect, node(app, "docked").rect
    app.expect(up[3] < height - 400 and up[3] - text[3] == 16, f"on the keyboard: {up}, {text}")
    app.type("more words than fit beside each other, so that a second line is needed")
    app.settle()
    high = node(app, "dock").rect
    app.expect(high[3] == up[3] and high[1] < up[1] - 36, f"grown upwards: {high}, was {up}")
    app.shot("dock")
    app.cmd("key ESCAPE")
    app.settle()
    low = node(app, "dock").rect
    app.expect(low[3] == height, f"back at the edge: {low}")

    def high():
        a, b, c, d = node(app, "docked").rect
        return d - b
    before = high()
    for start in ("the keyboard", "the edge"):  # on the keyboard the dock is lower, without the home indicator's part
        if start == "the keyboard":
            app.tap_node(node(app, "docked"))
            app.settle()
        app.tap_text("Present")
        app.wait_text("Above")
        app.settle()
        app.expect(not node(app, "dock"), "the dock stays while something is presented")
        app.tap_text("Fine")
        app.wait_for("the dock to come back", lambda: node(app, "dock"))
        app.settle()
        app.expect(high() == before, f"presented from {start}, the text is {high()} high afterwards, was {before}")


def links(app):
    app.tap_text("Links")
    app.shot("links")
    app.tap_text("terms of use")
    events(app, "link https://example.com/terms terms of use")
    page = node(app, "page").rect
    app.cmd(f"swipe 400 {page[3] - 200} 400 {page[1] + 100} 200")
    app.settle()
    app.shot("links-scrolled")
    app.cmd(f"swipe 400 {page[1] + 100} 400 {page[3] - 200} 200")
    app.settle()
    app.tap_text("the end")  # scrolls to it
    events(app, "link https://example.com/end the end")
    app.expect(app.cmd("clipboard"), "nothing to paste")
    press(app, node(app, "page"))
    app.wait_text("Copy")
    app.shot("edit-menu-of-read-only-text")
    for item in ("Cut", "Paste", "Delete"):  # the text is only to be read
        app.no_text(item)
    app.tap_text("Copy")


def press(app, n):
    """A long press in the middle of a node."""
    x, y = (n.rect[0] + n.rect[2]) // 2, (n.rect[1] + n.rect[3]) // 2
    app.cmd(f"touch down {x} {y}")
    time.sleep(1)
    app.cmd(f"touch up {x} {y}")
    app.settle()


def menus(app):
    """The edit menu: of a view of the app's own, of a text view and of a text field."""
    app.tap_text("Menu")
    press(app, node(app, "bubble"))
    app.expect(node(app, "events").text == "show | above", node(app, "events").text)
    app.shot("edit-menu")
    app.no_text("Cut")
    app.no_text("Nobody does this")
    app.tap_text("Copy")
    events(app, "show | above | copied, hidden | hide")
    app.no_text("Copy")
    app.expect(app.cmd("clipboard") == "A bubble", app.cmd("clipboard"))
    press(app, node(app, "bubble"))
    app.tap_text("Flag")
    events(app, "show | above | flagged | hide")
    press(app, node(app, "bubble"))
    app.tap_node(node(app, "events"))  # elsewhere
    app.no_text("Flag")

    words = node(app, "words").rect
    for _ in range(2):
        app.cmd(f"tap {words[0] + 60} {words[1] + 42}")
    app.settle()
    app.shot("edit-menu-of-text")
    for item in ("Cut", "Copy", "Paste"):
        app.wait_text(item)
    app.tap_text("Shout")
    app.expect(node(app, "words").text == "WORDS to say aloud", node(app, "words").text)

    app.tap_node(node(app, "line"))
    press(app, node(app, "line"))
    app.no_text("Copy")  # there is no text yet
    app.tap_text("Paste")
    app.expect(node(app, "line").text == "A bubble", node(app, "line").text)
    app.no_text("Paste")
    press(app, node(app, "line"))
    app.tap_text("Select All")
    app.tap_text("Cut")
    app.expect(not node(app, "line").text, node(app, "line").text)
    app.cmd("key ESCAPE")


def cell_menus(app):
    """The edit menu of rows and items, by the methods that their delegates had before context menus."""
    app.tap_text("Rows")
    app.wait_text("second row")
    press(app, app.find("second row"))
    app.shot("edit-menu-of-row")
    for item in ("Copy", "Paste", "Mark"):
        app.wait_text(item)
    app.no_text("Cut")
    app.no_text("Not of the cell")
    app.tap_text("Copy")
    events(app, "copy: row 1")
    press(app, app.find("second row"))
    app.tap_text("Mark")
    events(app, "mark second row")
    press(app, app.find("first row"))  # the delegate wants no menu for this one, so a press is a slow tap
    app.no_text("Copy")
    events(app, "selected 0")
    press(app, app.find("second row"))
    app.tap_text("Copy")
    events(app, "copy: row 1")
    app.tap_text("Rows")  # again: a menu that has gone keeps nothing of the page
    events(app, "the last table is gone")
    press(app, app.find("item 2"))
    app.no_text("Paste")
    app.tap_text("Copy")
    events(app, "copy: item 2")


def new_menu(app):
    """The edit menu of an interaction, for a view that is not the first responder."""
    app.tap_text("Newer")
    press(app, app.find("A new bubble"))
    events(app, "mine comes | is there")  # and the tap on the events, which is one elsewhere, hides it
    app.no_text("Star")
    press(app, app.find("A new bubble"))
    app.shot("edit-menu-of-interaction")
    app.tap_text("Star")
    events(app, "mine comes | is there | mine goes | starred")
    press(app, app.find("A new bubble"))
    app.tap_text("Copy")
    events(app, "mine comes | is there | mine goes | copied")

    # While something is typed elsewhere, the menu is still that of the view, and of what is at the point in it.
    app.tap_node(node(app, "draft"))
    app.type("a draft")
    press(app, app.find("A new bubble"))
    app.wait_text("Star")
    for item in ("Paste", "Select", "Select All"):
        app.no_text(item)
    app.tap_text("Copy")
    events(app, "mine comes | is there | mine goes | copied")
    press(app, app.find("An inner bubble"))
    app.no_text("Select All")
    app.tap_text("Copy")
    events(app, "copied, hidden")
    app.expect(app.cmd("clipboard") == "An inner bubble", app.cmd("clipboard"))
    app.tap_text("Ask it")
    app.no_text("Paste")
    app.tap_text("Select All")
    app.wait_text("Copy")  # of the text that is selected now
    app.no_text("Paste")
    app.tap_text("Copy")
    app.expect(app.cmd("clipboard") == "what was said", app.cmd("clipboard"))
    app.expect(node(app, "draft").text == "a draft", node(app, "draft").text)
    app.cmd("key ESCAPE")


def previews(app):
    """A long press that a context menu takes is no tap, also when it has only a preview, which is not shown here."""
    app.tap_text("Preview")
    app.wait_text("preview row 2")
    for name, tapped in (("preview row {}", "selected row {}"), ("preview item {}", "selected item {}"), ("button {}", "fired {}")):
        for i in range(3):
            press(app, app.find(name.format(i)))
            events(app, tapped.format(0) if i == 0 else "")  # with no configuration it is a slow tap
        app.tap_node(app.find(name.format(1)))
        events(app, tapped.format(1))


def fruit(app):
    app.tap_text("Fruit")
    left, top, right, bottom = node(app, "fruit").rect
    x, middle = left + (right - left) // 6, (top + bottom) // 2
    app.shot("fruit")
    app.tap(x, middle + 62)  # the row below the chosen one
    events(app, "5 in 0")
    app.cmd(f"swipe {x} {middle} {x} {middle - 200} 1500")  # three rows, slowly
    events(app, "8 in 0")
    app.cmd(f"swipe {x} {middle} {x} {top + 10} 60")  # a flick turns further and stops at a row, or the end
    app.settle()
    app.expect(re.fullmatch(r"(9|10|11) in 0", node(app, "events").text), node(app, "events").text)
    app.tap_node(node(app, "events"))
    app.tap_text("green")
    events(app, "1 in 2")
    app.tap_text("Turn to Kiwi")  # by the app: no callback
    app.settle()
    app.expect(not node(app, "events").text, node(app, "events").text)
    app.shot("fruit-turned")


def picker_for_keyboard(app):
    """A picker as an inputView is as high each time it is shown."""
    width, height = map(int, re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())
    rects = []
    for _ in range(2):
        app.tap_node(node(app, "field"))
        app.wait_for("the picker", lambda: node(app, "keys"))
        app.settle()
        rects.append(node(app, "keys").rect)
        app.cmd("key ESCAPE")
        app.wait_for("the picker to go", lambda: not node(app, "keys"))
    app.expect(rects[0] == rects[1] and rects[0][3] == height and rects[0][3] - rects[0][1] == 500, f"{rects}")


def wheels(app):
    app.tap_text("Wheels")
    app.shot("wheels")
    app.tap_text("July")
    events(app, "2026-07-03 09:41")
    app.tap_text("31")
    events(app, "2026-07-31 09:41")
    app.tap_text("June")  # has 30 days
    events(app, "2026-06-30 09:41")
    app.tap_text("2027")
    app.settle()
    events(app, "2027-03-15 12:00")  # the maximum
    app.tap_text("Thu Jun 4")
    events(app, "2026-06-04 09:41")
    app.tap_text("PM")
    events(app, "2026-06-04 21:41")
    app.tap_text("42")
    app.settle()
    app.expect("21:42" in node(app, "events").text or "s" in node(app, "events").text, node(app, "events").text)
    app.shot("wheels-turned")


def compact(app):
    app.tap_text("Compact")
    app.wait_text(re.compile("^9:41.AM$"))
    app.wait_text("03.06.2026")
    app.wait_text("09:41")
    app.shot("compact")
    app.tap_text("Jun 3, 2026")
    app.wait_text("June 2026")
    app.shot("compact-calendar")
    app.tap_text("17")
    events_popup(app, "2026-06-17 09:41")
    app.tap_text("Next Month")
    app.wait_text("July 2026")
    app.tap_text("July 2026")
    app.wait_text("June 2026")  # the wheels show the date's own month
    app.settle()
    app.shot("compact-months")
    app.tap_text("August")
    app.wait_text("August 2026")
    app.tap(20, 1650)
    app.no_text("August 2026")
    app.wait_text("Aug 17, 2026")
    app.tap_node(node(app, "events"))
    app.tap_node(min((n for n in app.nodes() if re.match("9:41.AM$", n.text)), key=lambda n: n.rect[1]))
    app.settle()
    app.tap_text("10")
    app.settle()
    app.shot("compact-time")
    app.tap(20, 1650)
    events(app, "2026-08-17 10:41")


def events_popup(app, wanted):
    """The label is behind the popup, which a tap would close."""
    app.wait_for(f"the callbacks {wanted!r}", lambda: node(app, "events") and node(app, "events").text == wanted)


def inline(app):
    app.tap_text("Inline")
    app.shot("inline")
    app.tap_text("Previous Month")
    app.wait_text("May 2026")
    app.tap_text("12")  # before the minimum
    app.settle()
    app.expect(not node(app, "events").text, node(app, "events").text)
    app.tap_text("28")
    events(app, "2026-05-28 09:41")
    app.shot("inline-may")


def old_alerts(app):
    app.tap_text("Old")
    app.tap_text("Ask")
    app.wait_text("It cannot be undone.")
    events_popup(app, "will present | presented")
    app.shot("alert-view")
    app.tap_text("Later")
    app.no_text("Sure?")
    events(app, "will present | presented | clicked 2 | will dismiss 2 | dismissed 2 0")
    app.tap_text("Sign in")
    app.wait_text("Cancel")
    app.tap_text("OK")  # disabled without a name
    app.settle()
    events_popup(app, "will present | presented")
    app.type("me")
    app.tap_text("Password")
    app.type("secret")
    app.shot("alert-login")
    app.tap_text("OK")
    app.no_text("Cancel")
    events(app, "will present | presented | clicked 1 | me/secret | will dismiss 1 | dismissed 1 0")
    app.tap_text("Wait")
    app.wait_text("Working…")
    app.no_text("Working…")
    events(app, "will present | presented | will dismiss -1 | dismissed -1 0")
    app.tap_text("Choose")
    app.wait_text("Photo")
    app.settle()
    app.shot("action-sheet")
    app.tap_text("Remove")
    app.no_text("Photo")
    events(app, "will present | presented | clicked 0 | will dismiss 0 | dismissed 0")
    app.tap_text("Choose")
    app.wait_text("Photo")
    app.settle()
    app.tap(400, 300)  # outside
    app.no_text("Photo")
    events(app, "will present | presented | clicked 3 | will dismiss 3 | dismissed 3")
    app.tap_text("Modal")
    app.wait_text("Close it")
    app.settle()
    app.tap_text("Close it")
    app.no_text("Close it")
    events(app, "1")
    app.expect(not any("FAIL" in line for line in app.log), "\n".join(line for line in app.log if "FAIL" in line))


def find(app):
    """The panel that finds text: by its keys, buttons and options, in what is far down, and replacing."""
    app.tap_text("Find")
    app.settle()
    app.cmd("key f meta")
    app.settle()
    app.type("tree")
    app.wait_text("2 of 4")  # the caret is in the first
    top = app.wait_text("2 of 4").rect[1]
    app.cmd("key g meta")
    app.cmd("key g meta")
    app.wait_text("4 of 4")
    app.settle()
    app.shot("find-last")
    left, y, right, _ = node(app, "wood").rect
    strong = sum(n for (r, g, b), n in app.region(left, y, right, top - 14).items() if r > 240 and 180 < g < 230 and b < 60)
    app.expect(strong > 800, f"the last one is above the panel: {strong} pixels")
    app.cmd("key g shift meta")
    app.wait_text("3 of 4")
    app.cmd("key ENTER")
    app.wait_text("4 of 4")
    app.tap_text("Find Next")
    app.wait_text("1 of 4")  # around
    app.shot("find")
    app.tap_text("Find Options")
    app.tap_text("Whole Words")
    app.wait_text("2 of 3")
    app.tap_text("Find Options")
    app.tap_text("Ignore Case")
    app.wait_text("2 of 2")
    app.type("s")
    app.wait_text("Not Found")
    app.tap_text("Done")
    app.wait_for("the panel is gone", lambda: not any(n.text == "Done" for n in app.nodes()))
    app.expect(not app.gaps(), str(app.gaps()))


def check(app):
    find(app)
    units(app)
    editor(app)
    composer(app)
    docked(app)
    links(app)
    menus(app)
    cell_menus(app)
    new_menu(app)
    previews(app)
    fruit(app)
    picker_for_keyboard(app)
    wheels(app)
    compact(app)
    inline(app)
    old_alerts(app)
