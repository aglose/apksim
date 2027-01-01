"""SwiftUI's stacks, tabs, sheets, alerts and bars, in an app that is compiled as Xcode does it."""
import re


def check(app):
    app.wait_text("menu")
    for name, part in (("stack", stack), ("path", path), ("old", old), ("tabs", tabs), ("newtabs", new_tabs), ("pages", pages),
                       ("sheets", sheets), ("alerts", alerts), ("bars", bars), ("split", split)):
        go(app, name)
        part(app)


def go(app, where):
    app.cmd(f"open checkuinav://{where}")
    app.settle()


def back(app):
    app.cmd("back")
    app.settle()


def tap(app, *texts):
    for t in texts:
        app.tap_text(t)
        app.settle()


def above(app, text):
    """A hidden bar stands above the screen, where `nodes` still names it."""
    app.wait_for(f"{text!r} to leave", lambda: not (n := app.find(text)) or n.rect[3] <= 0)


def stack(app):
    app.wait_text("Fruits")
    app.shot("stack")
    tap(app, "Rename")
    app.wait_text("Obst")
    tap(app, "Apple")
    app.wait_text("Apple n 0 plain presented")
    tap(app, "More n", "Sweeter")
    app.wait_text("Apple n 1 sweet presented")  # what the environment gave its source changes
    app.shot("page")
    back(app)
    app.wait_text("seen +Apple -Apple")
    app.wait_text("path ")
    tap(app, "Pear", "Next")
    app.wait_text("Plum n 1 sweet presented")
    tap(app, "Leave")
    app.wait_text("Pear n 1 sweet presented")
    size = app.pixels()[:2]
    app.cmd(f"drag 4 {size[1] // 2} {size[0] - 40} {size[1] // 2} 250")  # back by a swipe from the edge
    app.settle()
    app.wait_text("path ")
    tap(app, "Two at once")
    app.wait_text("Kiwi n 1 sweet presented")
    back(app)
    app.wait_text("Fig n 1 sweet presented")
    tap(app, "Next", "To the start")
    app.wait_text("path ")
    tap(app, "Plain page", "plain page 0")
    app.wait_text("plain page 1")
    back(app)
    tap(app, "Extra", "extra page 0")
    app.wait_text("extra page 1")
    back(app)
    app.no_text("extra page 1")
    tap(app, "No Fruit")  # nothing says where a Double leads to
    app.wait_text("path ")
    go(app, "stack/Lemon/Lime")
    app.wait_text("Lime n 1 sweet presented")
    back(app)
    app.wait_text("Lemon n 1 sweet presented")


def path(app):
    app.wait_text("count 0")
    tap(app, "Push 7", "Push ab")
    app.wait_text("word ab")
    app.wait_text("count 2")
    tap(app, "Keep", "Clear")
    app.wait_text("start")
    app.wait_text("count 0")
    tap(app, "Restore")
    app.wait_text("word ab")
    back(app)
    app.wait_text("number 7")
    app.wait_text("count 1")


def old(app):
    app.wait_text("active no chosen none")
    app.shot("old")
    tap(app, "Simple", "simple 0")
    app.wait_text("simple 1")
    back(app)
    tap(app, "Right")
    app.wait_text("No way back")
    app.no_text("Old")
    tap(app, "Go back")
    app.wait_text("active no chosen none")
    tap(app, "Tag a")
    app.wait_text("page a")
    back(app)
    app.wait_text("active no chosen none")
    tap(app, "Choose b")
    app.wait_text("page b")
    back(app)
    tap(app, "Left")
    app.wait_text("page a")


def tabs(app):
    app.wait_text("home +home")
    app.shot("tabs")
    tap(app, "home count 0", "Mail")
    app.wait_text("mails 3 chosen 2")
    app.wait_text("3")  # the badge
    tap(app, "Read one")
    app.wait_text("mails 2 chosen 2")
    app.wait_text("2")
    tap(app, "Third")
    app.wait_text("third page")
    tap(app, "Home")
    app.wait_text("home +home +mail -home +home")
    app.wait_text("home count 1")
    tap(app, "Deeper")
    app.wait_text("deep in home")
    tap(app, "Home")  # the chosen tab goes back to its first page
    app.wait_text("home count 1")
    tap(app, "Without third")
    app.no_text("Third")
    tap(app, "To mail")
    app.wait_text("mails 2 chosen 2")


def new_tabs(app):
    tap(app, "one, go to two")
    app.wait_text("this is two")
    app.wait_text("new")
    tap(app, "Three")
    app.wait_text("this is three")
    tap(app, "Search")
    app.wait_text("this is find")
    tap(app, "One")
    app.wait_text("one, go to two")


def pages(app):
    app.wait_text("page number 0")
    w, h = app.pixels()[:2]
    app.cmd(f"drag {w - 60} {h // 2} 60 {h // 2} 200")
    app.wait_text("on page 1")
    app.settle()
    app.shot("pages")
    tap(app, "Last page")
    app.wait_text("page number 3")
    app.wait_text("on page 3")


def sheets(app):
    n = int(app.wait_text(re.compile(r"n \d+ detent medium")).text.split()[1])
    tap(app, "Sheet")
    text = app.wait_text(re.compile(rf"in the sheet {n} (plain|sweet)")).text
    half = app.find(text).rect[1]
    app.expect(half > app.pixels()[:2][1] * 0.45, f"the sheet is half as high as the screen, its text at {half}")
    app.shot("sheet")
    tap(app, "Count")
    app.wait_text(text.replace(str(n), str(n + 1)))
    tap(app, "Inner")
    app.wait_text("sheet in the sheet")
    app.cmd("appearance dark")
    app.settle()
    w, h = app.pixels()[:2]
    app.expect(app.pixel(4, h - 200) == (28, 28, 30), f"a sheet of a dark screen is a step brighter than the screen: {app.pixel(4, h - 200)}")
    app.cmd("appearance light")
    app.settle()
    tap(app, "Close it")
    app.wait_text(text.replace(str(n), str(n + 1)))
    tap(app, "Dismiss")
    app.wait_text("log sheet")
    app.wait_text(f"n {n + 1} detent medium")
    tap(app, "Item")
    app.wait_text("the Lime")
    app.shot("item")
    tap(app, "Another")
    app.wait_text("the Melon")
    app.no_text("the Lime")
    tap(app, "Done")
    app.no_text("the Melon")
    tap(app, "Cover")
    app.wait_text("covered")
    app.no_text("Cover")
    tap(app, "Close it")
    app.wait_text("Cover")
    tap(app, "Pop")
    app.wait_text("popped")
    tap(app, "Unpop")
    app.no_text("popped")


def alerts(app):
    app.wait_text("said nothing, closed name Ann")
    tap(app, "Show simple")
    app.wait_text("A message with 2 parts")
    app.shot("alert")
    tap(app, "Erase")
    app.wait_text("said erase, closed name Ann")
    tap(app, "Show simple", "Then")  # from one to the next
    app.wait_text("Bare")
    tap(app, "OK")
    app.wait_text("said then, closed name Ann")
    tap(app, "Show ask")
    app.wait_text("Who?")
    tap(app, "Ann")
    app.type("a")
    tap(app, "Set")
    app.wait_text("said set Anna, closed name Anna")
    tap(app, "Show dialog")
    app.wait_text("Which one?")
    app.shot("dialog")
    tap(app, "Second")
    app.wait_text("said second, closed name Anna")
    tap(app, "Show dialog", "Cancel")
    app.wait_text("said second, closed name Anna")
    tap(app, "Show old two")
    app.wait_text("with two")
    tap(app, "Go")
    app.wait_text("said go, closed name Anna")
    tap(app, "Show old sheet", "Red")
    app.wait_text("said red, closed name Anna")
    tap(app, "Show item")
    app.wait_text("A Date")
    tap(app, "Fine")
    app.wait_text("said Date, closed name Anna")
    tap(app, "Show error")
    app.wait_text("It went wrong")
    app.wait_text("Try it later")
    tap(app, "Pity")
    app.wait_text("said pity, closed name Anna")


def bars(app):
    app.wait_text("Principal")
    app.wait_text("below it")
    app.shot("bars")
    tap(app, "Star")
    app.wait_text("said star")
    tap(app, "More", "Menu two")
    app.wait_text("said two")
    tap(app, "Low right")
    app.wait_text("said two")  # it is disabled
    tap(app, "Write")
    app.type("abc")
    app.settle()
    app.shot("keys")
    tap(app, "Hide keys")
    app.wait_text("said hidden")
    app.wait_text("3 letters")
    tap(app, "Low right")
    app.wait_text("said low right")
    tap(app, "Bar off")
    above(app, "Principal")
    tap(app, "Bar on")
    app.wait_text("Principal")
    tap(app, "On")
    app.wait_text("second")
    above(app, "Principal")
    tap(app, "Close it")
    app.wait_text("Principal")


def split(app):
    app.wait_text("Places")  # on a phone one column at a time
    tap(app, "Link west")
    app.wait_text("value west")
    back(app)
    app.wait_text("Places")
    app.shot("split")

    pad = type(app)(app.ipa, "CheckUINavigationPad", args=["--device", "ipad"])
    try:
        pad.wait_text("menu")
        go(pad, "split")
        pad.wait_text("detail none")
        tap(pad, "Show Sidebar", "Go south")  # upright the first column lies over the other
        pad.wait_text("detail south")
        tap(pad, "Link west")  # takes the place of the detail, and the column goes
        pad.wait_text("value west")
        pad.no_text("detail south")
        pad.no_text("Places")
        pad.expect(not any(n.text == "Detail" for n in pad.nodes()), "there is a way back to what the link replaced")
        pad.cmd("rotate landscape")
        pad.settle()
        pad.wait_text("Places")
        pad.wait_text("value west")
        tap(pad, "Link west")
        pad.wait_text("value west")
        pad.shot("split")
        pad.expect(not pad.gaps(), f"gaps: {pad.gaps()}")
    finally:
        pad.close()
