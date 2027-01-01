"""What a finger takes hold of: see App.swift."""
import time

GAPS = {"CALayer.compositingFilter"}


def page(app, name):
    app.cmd("open checkhands://" + name)
    app.settle()


def said(app, start, text):
    return sum(text in l for l in app.log[start:])


def drag(app, x, y1, y2):
    """Slowly, and at rest at its end: how far it is decides, not how fast."""
    app.cmd(f"touch down {x} {y1}")
    for i in range(1, 11):
        app.cmd(f"touch move {x} {int(y1 + (y2 - y1) * i / 10)}")
        time.sleep(.03)
    time.sleep(.3)
    app.cmd(f"touch up {x} {y2}")
    app.settle()


def check(app):
    app.wait_text("page none")
    w, h, *_ = app.pixels()
    zoom(app, w, h)
    small(app, w, h)
    groups(app)
    menus(app)
    lights(app)
    app.relaunch("--device", "iPad")
    app.wait_text("page none")
    w, h, *_ = app.pixels()
    card(app, w, h)


def zoom(app, w, h):
    page(app, "Zoom")
    for kind, tells in (("Push", 0), ("Full", 1), ("Sheet", 1)):
        app.tap_text(kind)
        app.wait_text("page " + kind)
        app.settle()
        was = len(app.log)
        drag(app, w // 2, int(h * .3), int(h * .38))
        app.wait_text("page " + kind)  # not far enough
        app.expect(not said(app, was, "went"), kind + ": it stays")
        drag(app, w // 2, int(h * .3), int(h * .8))
        app.no_text("page " + kind)
        app.wait_text("Push")
        app.expect(said(app, was, "went") == tells, f"{kind}: the delegate hears once that it went: {app.log[was:]}")
    app.tap_text("Halves")
    app.wait_text("page Halves")
    app.settle()
    high = app.wait_text("page Halves").rect[1]
    drag(app, w // 2, int(h * .3), int(h * .7))
    low = app.wait_text("page Halves").rect[1]
    app.expect(low > high + h * .2, f"first to the smaller detent: from {high} to {low}")
    drag(app, w // 2, int(h * .6), int(h * .97))
    app.no_text("page Halves")
    # The preferred transition goes while the page is there: the page can no longer be dragged, and the app lives.
    app.tap_text("Full")
    app.tap_text("Forget")
    drag(app, w // 2, int(h * .3), int(h * .8))
    app.wait_text("page Full")
    app.tap_text("Leave")
    app.no_text("page Full")
    was = len(app.log)
    app.tap_text("Held")
    app.wait_text("page Held")
    app.settle()
    drag(app, w // 2, int(h * .3), int(h * .8))
    app.wait_text("page Held")
    app.expect(said(app, was, "tried") == 1 and not said(app, was, "will go"), f"held, and the delegate hears of it: {app.log[was:]}")


def small(app, w, h):
    page(app, "Small")
    app.wait_text("playing")
    was = len(app.log)
    app.cmd(f"swipe {w // 2} {int(h * .7)} {w // 2} {int(h * .5)} 400")
    app.settle()
    app.expect(said(app, was, "bar ") == 1, f"small, once: {app.log[was:]}")
    app.shot("small")
    # Back to the whole bar, then down to the end, where the bar becomes small close to the last row.
    app.cmd(f"swipe {w // 2} {int(h * .4)} {w // 2} {int(h * .55)} 400")
    app.settle()
    for _ in range(8):
        app.cmd(f"swipe {w // 2} {int(h * .75)} {w // 2} {int(h * .25)} 150")
    app.settle()
    app.wait_text("Row 39")
    app.cmd(f"swipe {w // 2} {int(h * .5)} {w // 2} {int(h * .53)} 400")
    app.settle()
    was = len(app.log)
    app.cmd(f"swipe {w // 2} {int(h * .7)} {w // 2} {int(h * .5)} 800")
    app.settle()
    app.expect(said(app, was, "bar ") <= 1, f"no flicker at the end: {app.log[was:]}")


def groups(app):
    page(app, "Groups")
    was = len(app.log)
    for t in ("Pin", "More"):
        app.wait_text(t)
    app.no_text("Old")
    time.sleep(1)
    app.expect(said(app, was, "layout") <= 1 and not any("never settles" in l for l in app.log), f"the bar comes to rest: {app.log[was:][:5]}")
    app.shot("groups")
    app.tap_text("Pin")
    app.wait_for("the action", lambda: said(app, was, "did Pin"))
    app.tap_text("More")
    app.wait_text("Mid")
    app.tap_text("Extra")
    app.wait_for("the action", lambda: said(app, was, "did Extra"))
    app.settle()
    app.tap_text("Unpin")
    app.no_text("Pin")


def menus(app):
    page(app, "Menus")
    was = len(app.log)
    app.tap_text("Low")
    first, now, late = (app.wait_text(t) for t in ("First", "Now", "Late"))
    app.settle()
    first, now, late, low = (app.wait_text(t).rect[1] for t in ("First", "Now", "Late", "Low"))
    app.expect(late < now < first < low, f"the first one is next to the finger: {late, now, first, low}")
    app.expect((said(app, was, "asked 1"), said(app, was, "asked 2"), said(app, was, "asked late")) == (1, 0, 1), f"each is asked once: {app.log[was:]}")


def lights(app):
    page(app, "Lights")
    app.wait_text("lights true own view true")
    for tap in ("Pulse", "Change", "Away"):
        app.tap_text(tap)
        time.sleep(.5)
        app.wait_text("lights true own view true")
    app.tap_text("Stop")
    app.wait_text("lights false none view true")


def card(app, w, h):
    page(app, "Zoom")
    app.tap_text("Card")
    top = app.wait_text("page Card")
    app.settle()
    top = app.wait_text("page Card").rect[1]
    drag(app, w // 2, int(h * .45), int(h * .3))
    app.expect(abs(app.wait_text("page Card").rect[1] - top) <= 1, "a card does not go up")
    drag(app, w // 2, int(h * .45), int(h * .5))
    app.expect(abs(app.wait_text("page Card").rect[1] - top) <= 1, "a short way: it goes back")
    was = len(app.log)
    drag(app, w // 2, int(h * .4), int(h * .7))
    app.no_text("page Card")
    app.expect(said(app, was, "went") == 1, "the delegate hears that it went")
