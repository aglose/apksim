"""SwiftUI's kernel under an app that is compiled as Xcode does it, against a module that does not know our requirements."""
import re


def check(app):
    def lines(start):
        return [s for s in app.log if s.startswith(start)]

    app.wait_text("launched, active, opened 0")
    state(app)
    objects(app)
    uikit(app, lines)
    layout(app)
    app.cmd("open checkuicore://page/two")
    app.wait_text("launched, active, opened 2")
    app.wait_for("the app's onChange", lambda: lines("app opened 2"))


def state(app):
    for t in ["n 0", "even 0 blue", "a 0 blue", "appeared", "widest 30", "doubled 2 updated"]:
        app.wait_text(t)
    app.tap_text("a 0 blue")
    app.wait_text("a 1 blue")
    app.tap_text("even 0 blue")
    app.wait_text("even 1 blue")
    app.tap_text("plus")
    app.wait_text("odd 0 blue")  # another view, with a state of its own
    app.wait_text("changed to 1")
    app.tap_text("plus")
    app.wait_text("even 0 red")
    app.wait_text("a 1 red")
    held = app.find(re.compile("odd|even")).rect  # a button goes while a finger is on it
    at = f"{(held[0] + held[2]) // 2} {(held[1] + held[3]) // 2}"
    app.cmd("touch down " + at)
    app.tap_text("plus")
    app.cmd("touch cancel " + at)
    app.tap_text("plus")
    app.settle()
    app.tap_text("shuffle")
    app.no_text("b 0 red")
    app.wait_text("widest 20")
    app.settle()
    app.expect(app.find("c 0 red").rect[1] < app.find("a 1 red").rect[1], "c is above a, whose state it kept")
    app.tap_text("seen 0")
    app.wait_text("seen 1")
    app.tap_text("doubled 2 updated")
    app.wait_text("doubled 8 updated")
    app.tap_text("id 0 red")
    app.wait_text("id 1 red")
    app.tap_text("new id")
    app.wait_text("id 0 red")
    app.shot("state")


def objects(app):
    app.tap_text("Objects")
    app.wait_text("clock 1 ticks 0")
    app.wait_text("loaded 0")
    app.tap_text("tick")
    app.wait_text("clock 1 ticks 1")
    app.wait_text("watched 1")
    app.tap_text("late 0")
    app.wait_text("late 1")
    app.tap_text("watched 1")
    app.wait_text("clock 1 ticks 11")
    app.tap_text("turn 0")
    app.wait_text("loaded 1")  # the task with another id
    app.wait_text("clock 1 ticks 11")  # and not a second clock
    app.tap_text("name: nobody")
    app.wait_text("name: somebody")
    app.tap_text("hide")
    app.no_text("waiting")
    app.wait_text("cancelled")


def uikit(app, lines):
    app.tap_text("UIKit")
    app.wait_text("UIKit 0 green, update 1")
    app.wait_for("the page's viewDidAppear", lambda: lines("page appeared in UINavigationController"))
    app.tap_text("count 0")
    app.wait_text("UIKit 1 green, update 2")
    app.wait_text("page 1")
    app.tap_text("UIKit 1 green, update 2")
    app.wait_text("pressed 1")
    app.tap_text("kept 0")
    app.wait_text("kept 1")
    app.settle()
    bar = next(n for n in app.nodes() if n.id == "bar").rect
    width = app.pixels()[0]
    app.expect(abs(bar[2] - bar[0] - (width - 32) / 2) <= 2 and bar[3] - bar[1] == 12, f"the bar has the size that the app gives it: {bar} of {width}")
    app.shot("uikit")
    app.tap_text("drop")
    app.wait_for("the view's end", lambda: lines("dismantled after "))


def layout(app):
    app.tap_text("Layout")
    app.wait_text("first")
    app.settle()
    x = [app.find(t).rect[0] for t in ("first", "second", "third")]
    app.expect(x[1] - x[0] == 40 and x[2] - x[1] == 40, f"the app's layout: {x}")
    app.tap_text("wider")
    app.settle()
    x = [app.find(t).rect[0] for t in ("first", "second", "third")]
    app.expect(x[1] - x[0] == 120 and x[2] - x[1] == 120, f"the app's layout after its change: {x}")
    app.expect(app.find("right").rect[2] - app.find("left").rect[0] == 600, "a spacer takes what is left")
    app.wait_text("up")
    app.tap_text("loud")
    app.wait_text("off")
    r = app.find("corner").rect
    app.expect(app.pixel(r[2] - 220, r[1])[2] > 200, "the text is in the corner of a blue box")
    app.shot("layout")
