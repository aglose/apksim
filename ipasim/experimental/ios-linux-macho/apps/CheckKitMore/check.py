"""Smaller classes of UIKit that the other checks leave out: each page is opened by its name."""
import re
import time

GAPS = {"UICloudSharingController: there is no iCloud"}


def said(app, start, text):
    return [s for s in app.log[start:] if text in s]


def page(app, name):
    was = len(app.log)
    app.cmd("open checkkit://" + name)
    app.settle()
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    return was


def hears(app, was, text):
    app.wait_for(f"“{text}” in the log", lambda: said(app, was, text))


def near(pixel, colour, by=25):
    return all(abs(a - b) <= by for a, b in zip(pixel, colour))


def check(app):
    app.wait_text("page none")
    data(app)
    files(app)
    lists(app)
    touch(app)
    scenes(app)
    glass(app)
    badge(app)
    ticks(app)
    turns(app)
    suggestions(app)
    items(app)
    months(app)
    large(app)
    was = page(app, "Focus")
    app.expect(said(app, was, "focus system 0"), "an iPhone has a focus system")
    app.relaunch("--device", "iPad")
    app.wait_text("page none")
    alone(app, "Traits")
    focus(app)


def focus(app):
    was = page(app, "Focus")
    app.expect(said(app, was, "focus system 1"), "an iPad has no focus system")

    def key(name, text):
        at = len(app.log)
        app.cmd("key " + name)
        hears(app, at, text)
    key("TAB", "focus spot 0 heading 16")
    hears(app, was, "spot 0 animated")
    key("RIGHT", "focus spot 1 heading 8")
    key("DOWN", "focus spot 2 heading 2")  # through the guide
    key("UP", "focus spot 1 heading 1")
    key("LEFT", "focus spot 0 heading 4")
    key("LEFT", "focus stays")
    key("TAB", "focus row 0")
    key("DOWN", "focus row 2")  # the second row cannot have it
    app.shot("focus")
    for i in range(3, 9):
        key("DOWN", f"focus row {i}")
    app.expect(app.find("row 0") is None or app.find("row 0").rect[1] < 600, "the list did not scroll")
    key("ENTER", "chose row 8")
    # A row keeps the focus when its cell goes to another one, or all are loaded again.
    app.cmd("swipe 300 950 300 650 200")
    app.cmd("swipe 300 950 300 650 200")
    app.settle()
    app.expect(not app.find("row 8"), "row 8 is still there")
    at = len(app.log)
    app.cmd("swipe 300 650 300 950 200")
    app.cmd("swipe 300 650 300 950 200")
    hears(app, at, "cell of row 8 has it")  # without a key
    app.settle()
    app.cmd("swipe 300 950 300 650 200")
    app.cmd("swipe 300 950 300 650 200")
    app.settle()
    key("DOWN", "focus row 9")
    app.tap_text("Reload")
    app.settle()
    key("ENTER", "chose row 9")
    key("UP", "focus row 8")
    app.tap_text("Insert")  # above it, so that it is in another place when its cell goes
    app.settle()
    app.cmd("swipe 300 950 300 650 200")
    app.cmd("swipe 300 950 300 650 200")
    app.settle()
    key("DOWN", "focus row 9")
    key("UP", "focus row 8")
    key("TAB", "focus UITextField")
    app.cmd("type hello")
    app.wait_text("hello")
    key("TAB shift", "focus row 8")


def glass(app):
    page(app, "Glass")
    app.shot("glass")
    regular, clear, tinted, plain = (app.pixel(2 * (60 + 90 * i), 380) for i in range(4))
    # Over solid red the fitted light curves give 0.43 and 0.10 in green and blue.
    app.expect(near(regular, (255, 109, 109), 8) and near(clear, (255, 26, 26), 8), f"glass is {regular} and {clear}")
    app.expect(spread(app, 180, 312) > 150 and spread(app, 70, 350) < 60 and spread(app, 170, 350) < 60, f"nothing is blurred: {spread(app, 70, 350)} {spread(app, 170, 350)}")
    app.expect(tinted[2] > 180 and tinted[1] < 40, f"tinted glass is {tinted}")
    app.expect(near(plain, (0, 255, 0)), f"the colour effect is {plain}")
    app.expect(near(app.pixel(2 * 22, 2 * 152), (255, 0, 0)), "the glass has corners")
    app.expect(near(app.pixel(150, 1000), (0, 0, 255), 40) and near(app.pixel(640, 1000), (255, 255, 0), 40), "the background does not go on")


def spread(app, x, y):
    row = [app.pixel(2 * x + i, 2 * y)[0] for i in range(17)]
    return max(row) - min(row)


def badge(app):
    page(app, "Badge")
    app.shot("badge")
    mail = app.find("Mail").rect
    app.expect(app.find("7"), "no badge")
    app.expect(near(app.pixel(400, 1390), (255, 255, 255), 30), "no wash behind the app's bar")
    app.tap_text("hide")
    app.settle()
    app.expect(near(app.pixel(400, 1390), (255, 0, 0)), "the wash stays")
    app.cmd(f"tap {(mail[0] + mail[2]) // 2} {(mail[1] + mail[3]) // 2}")
    app.settle()
    app.expect(not app.find("7"), "the badge stays")


def ticks(app):
    was = page(app, "Ticks")
    app.shot("ticks")
    app.expect(app.find("mid"), "no titles")
    s = app.find("ticks").rect
    y, middle = (s[1] + s[3]) // 2, (s[0] + s[2]) // 2
    app.cmd(f"swipe {middle} {y} {s[2] - 60} {y} 300")
    hears(app, was, "slider 100")


def turns(app):
    was = page(app, "Turns")
    hears(app, was, "page 2")
    hears(app, was, "stops before 3")
    app.expect(len(said(app, was, "page 1")) == 1, "a page is told of twice")
    hears(app, was, "timers looked at")
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))
    app.settle()
    app.shot("turns")
    r = app.find("still").rect
    blue = sum(n for p, n in app.region(*r).items() if near(p, (0, 0, 255)))
    app.expect(400 < blue < 620, f"{blue} pixels of the bar are filled")


def suggestions(app):
    was = page(app, "Suggest")
    app.expect(not app.find("pears"), "suggestions before the search")
    bar = next(n for n in app.nodes() if "EditText" in str(n))
    app.cmd(f"tap {(bar.rect[0] + bar.rect[2]) // 2} {(bar.rect[1] + bar.rect[3]) // 2}")
    app.wait_text("pears")
    app.settle()
    app.shot("suggest")
    app.tap_text("pears")
    hears(app, was, "suggested pears 42")
    app.settle()
    app.expect(not app.find("pears"), "the suggestions stay")


def items(app):
    was = page(app, "Items")
    app.cmd("tap 70 235")
    hears(app, was, "primary checkkit://Gone {0, 4}")
    app.cmd("touch down 70 235")
    app.wait_text("Mine")
    app.cmd("touch up 70 235")
    app.expect(app.find("Copy Link"), "the default menu is not there")
    hears(app, was, "menu is there")
    app.tap_text("Mine")
    hears(app, was, "menu goes")
    app.settle()
    app.cmd("tap 70 350")  # without an action the menu comes at once
    app.wait_text("one")
    app.tap_text("one")
    hears(app, was, "mine one")
    app.settle()
    app.cmd("tap 70 475")  # plain text
    app.cmd("tap 70 590")  # a link that is no URL
    app.settle()
    app.cmd("tap 70 707")  # the app wants no menu
    hears(app, was, "no menu")
    at = len(app.log)
    app.cmd("touch down 70 707")
    hears(app, at, "no menu")
    app.cmd("touch up 70 707")
    app.settle()
    app.expect(not app.find("Copy") and len(said(app, was, "menu is there")) == 2, "a menu that the app did not want")


def months(app):
    was = page(app, "Months")
    app.cmd("swipe 700 700 100 700 250")
    hears(app, was, "month 4 after 3")
    hears(app, was, "month 6 after 4")  # turned to while the first change was told
    app.wait_text("June 2024")


def large(app):
    was = page(app, "Large")
    app.expect(said(app, was, "large 0"), "large content at an ordinary text size")
    app.cmd("fontscale 3")
    hears(app, was, "large now 1")
    app.cmd("touch down 100 250")
    app.wait_text("First item")
    app.settle()
    app.shot("large")
    app.cmd("touch move 450 250")
    app.wait_text("Second item")
    app.cmd("touch up 450 250")
    hears(app, was, "ended on Second item")
    app.settle()
    app.expect(not app.find("Second item"), "it stays")
    app.cmd("fontscale 1")


def alone(app, name):
    """a page that checks itself: "ok ...", "FAIL ..." and "done NAME" in the log"""
    was = page(app, name)
    hears(app, was, "done " + name)
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))


def data(app):
    alone(app, "Fields")
    alone(app, "Updates")
    alone(app, "Asset")
    app.settle()
    app.expect(near(app.pixel(120, 240), (255, 0, 0)), "red by day: %s" % (app.pixel(120, 240),))
    app.expect(near(app.pixel(240, 240), (0, 0, 255)), "blue by night: %s" % (app.pixel(240, 240),))


def lists(app):
    alone(app, "Layouts")
    was = page(app, "Drops")

    def drag(text, onto):
        a, b = ([(r[0] + r[2]) // 2, (r[1] + r[3]) // 2] for r in (app.find(text).rect, app.find(onto).rect))
        x, y = b
        app.cmd("touch down %d %d" % tuple(a))
        app.wait_for("the lift", lambda: said(app, was, "lifted " + text))
        for i in range(1, 6):
            app.cmd("touch move %d %d" % (a[0] + (x - a[0]) * i // 5, a[1] + (y - a[1]) * i // 5))
        app.cmd("touch up %d %d" % (x, y))
    app.wait_text("row 1")
    drag("row 0", "row 1")
    app.wait_text("loading")
    app.shot("placeholder")
    order = [app.find(t).rect[1] for t in ("row 0", "loading", "row 1", "row 2")]
    app.expect(order == sorted(order), "the order of the rows: %s" % order)
    app.tap_text("loading")
    app.tap_text("row 1")
    hears(app, was, "chose 1 row 1")
    app.expect(not said(app, was, "chose 1 loading"), "the app heard of the placeholder")
    app.tap_text("Load")
    app.wait_text("new 1")
    app.settle()
    app.expect(not app.find("loading"), "the placeholder stays")
    hears(app, was, "table 4 rows, none waits")
    drag("item 0", "item 2")
    app.wait_text("…")
    app.tap_text("Load")
    app.wait_text("new 2")
    app.tap_text("item 2")
    hears(app, was, "chose item 3")
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))


def files(app):
    alone(app, "Managed")
    was = page(app, "Browser")
    app.wait_text("My Papers")
    app.settle()
    app.shot("launch")
    app.tap_text("other")  # another type
    app.tap_text("Letters")
    app.tap_text("dear")
    hears(app, was, "open dear dear")
    app.expect(not said(app, was, "picked other"), "a file of another type was opened")
    app.wait_for("the launch view to go", lambda: not app.find("My Papers"))
    app.tap_text("Write")
    app.wait_text("changed")
    app.settle()
    app.shot("document")
    app.tap_text("Undo")
    app.settle()
    app.tap_text("Back")
    app.wait_text("My Papers")
    app.tap_text("Create Document")
    hears(app, was, "imported new.txt")
    hears(app, was, "open new fresh")
    app.settle()
    app.tap_text("Back")
    app.wait_text("My Papers")
    app.settle()
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))


def touch(app):
    alone(app, "Selection")
    app.settle()
    app.shot("loupe")
    was = page(app, "TextDrop")

    def drag(to, rest=0):
        at = len(app.log)
        app.tap_text("Second")
        hears(app, at, "at ")
        a = [int(n) for n in said(app, at, "at ")[-1].split("at ")[1].split()[:2]]
        app.cmd("touch down %d %d" % tuple(a))
        hears(app, at, "drags two")
        for i in range(1, 6):
            app.cmd("touch move %d %d" % (a[0] + (to[0] - a[0]) * i // 5, a[1] + (to[1] - a[1]) * i // 5))
        if rest:
            hears(app, at, "opened")
        else:
            app.shot("drop")
        app.cmd("touch up %d %d" % tuple(to))
        hears(app, at, "drag ended")
        app.settle()
        app.tap_text("Texts")
        hears(app, at, "texts")
        return said(app, at, "texts")[-1].split("texts ")[1]
    # Within a text it moves, into another it is copied, and the paste delegate has its say.
    app.expect(drag((560, 240)).startswith("[one  threetwo] [kept] []"), "\n".join(app.log[was:]))
    # One that is refused where it goes stays where it was.
    for n in (1, 2):
        app.tap_text("Refuse")
        hears(app, was, f"refuses {n}")
        at = len(app.log)
        app.expect(drag((60, 240)).startswith("[one  threetwo] [kept] []"), "\n".join(app.log[at:]))
        app.expect(said(app, at, "refused two"), "nobody was asked")
    app.tap_text("Refuse")
    hears(app, was, "refuses 0")
    app.expect(drag((300, 620)).startswith("[one  threetwo] [kept] [two]"), "\n".join(app.log[was:]))
    app.expect(drag((300, 440)).startswith("[one  threetwo] [TWO] [two]"), "\n".join(app.log[was:]))
    drag((160, 764), rest=1)
    app.tap_text("Paste")
    hears(app, was, "now PASTEDTWO")
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))
    was = page(app, "Pencil")
    app.cmd("pencil tap 100 240")
    hears(app, was, "tap 30 20 prefers 1")
    app.cmd("pencil prefers tap palette")
    app.cmd("pencil tap")
    hears(app, was, "tap 0 0 prefers 3")
    app.cmd("pencil squeeze")
    hears(app, was, "squeeze 0 away")
    hears(app, was, "squeeze 2 away")
    app.cmd("band 50 210 420 420 shift")
    hears(app, was, "band 0,1 after 1 with 1")
    for wrong in ("band 1 2 3 4x", "band 1 2 3 nan", "band 1 2 3 1e300", "band 1 2 3 4 shft", "pencil tap 1", "pencil tap a 2", "pencil tap 1 2 3",
                  "pencil squeeze soon", "pencil only maybe", "pencil hover"):
        app.expect(app.raw(wrong).startswith("error:"), f"`{wrong}` is taken")


def scenes(app):
    alone(app, "Traits")
    was = page(app, "Scene")
    hears(app, was, "goes on with check.mine")
    app.tap_text("Menu")
    app.wait_text("Open Here")
    app.expect(not app.find("Not here"), "an action for another window is in the menu")
    app.tap_text("Open Here")
    hears(app, was, "opened here")
    app.settle()
    app.cmd("pinch 340 550 60 200")
    hears(app, was, "asked for a scene at 1")
    hears(app, was, "no scene: UISceneErrorDomain 0")
    app.tap_text("Lock")
    hears(app, was, "geometry 393x852 locked 1, was 393x852 locked 0")
    app.cmd("rotate left")
    app.settle()
    app.expect(not said(app, was, "geometry 852"), "it turned although it is locked")
    app.tap_text("Lock")
    hears(app, was, "geometry 852x393 locked 0")  # the device lies on its side since then
    app.cmd("rotate portrait")
    hears(app, was, "geometry 393x852 locked 0, was 852x393")
    app.settle()
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))
    was = page(app, "Absent")
    hears(app, was, "no hinge")
    hears(app, was, "not shared: NSCocoaErrorDomain")
    app.wait_text("My List")
    app.settle()
    app.shot("cloud")
    app.tap_text("Done")
    app.no_text("My List")
    app.cmd("hinge 90")
    hears(app, was, "hinge 1.57 2")
    app.cmd("hinge 180")
    hears(app, was, "hinge 3.14 3")
    app.cmd("hinge off")
    app.wait_for("the hinge to be gone", lambda: len(said(app, was, "no hinge")) == 2)
    app.expect(not said(app, was, "FAIL"), "\n".join(said(app, was, "FAIL")))
