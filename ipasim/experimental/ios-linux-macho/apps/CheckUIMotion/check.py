"""What moves, gestures and accessibility in the real window."""
import re
import time


def check(app):
    app.wait_text("widen")
    moves(app)
    app.tap_text("Fingers")
    app.wait_text("nothing")
    taps(app)
    drags(app)
    order(app)
    scroll(app)
    app.tap_text("Says")
    says(app)
    app.tap_text("Drops")
    drops(app)


def middle(app, text):
    a, b, c, d = app.find(text).rect
    return (a + c) // 2, (b + d) // 2


def moves(app):
    x = app.find("right").rect[0]
    app.tap_text("widen")
    app.settle()  # waits for the second that it takes
    app.expect(app.find("right").rect[0] - x > 300, "settle waits until all has moved")
    app.wait_text("done 1")
    app.tap_text("show")
    app.settle()
    app.wait_text("guest")
    app.shot("moves")
    app.tap_text("show")
    app.settle()
    app.no_text("guest", 1)
    x = app.find("bird").rect[0]
    app.tap_text("fly")
    app.settle()
    app.expect(app.find("bird").rect[0] > x + 300, "the bird is at the other side")
    x = app.find("heart").rect[0]
    app.tap_text("beat")
    app.settle()
    app.expect(abs(app.find("heart").rect[0] - x) < 2, "the last phase is the first one")
    app.wait_text("key 0")
    app.tap_text("turn")
    app.settle()
    app.wait_text("key 30")
    app.wait_text("ticks")
    app.tap_text("show")  # the page goes while the guest is still on its way out
    app.settle()
    x, y = middle(app, "show")
    a, b = middle(app, "Fingers")
    app.cmd(f"tap {x} {y}")
    app.cmd(f"tap {a} {b}")
    app.settle()
    app.wait_text("nothing")
    app.no_text("guest", 1)
    app.tap_text("Moves")
    app.wait_text("widen")


def taps(app):
    x, y = middle(app, "taps")
    app.tap(x, y)
    app.wait_text("once")
    app.cmd(f"touch down {x} {y}")
    app.cmd(f"touch up {x} {y}")
    app.cmd(f"touch down {x} {y}")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("twice")
    a, b, c, d = app.find("where").rect
    app.tap((a + c) // 2, (b + d) // 2)
    app.wait_text(re.compile(r"^at 1(49|50|51),2[123]$"))
    x, y = middle(app, "inner")
    app.tap(x, y)
    app.wait_text("outer 0 inner 1 both 0")
    app.tap(x + 300, y)
    app.wait_text("outer 1 inner 1 both 0")
    app.tap(*middle(app, "simultaneous"))
    app.wait_text("outer 1 inner 2 both 1")
    app.tap(*middle(app, "priority"))
    app.wait_text("outer 2 inner 2 both 1")
    app.tap_text("button in it")
    app.wait_text("button")
    app.tap(*middle(app, "dead"))
    app.settle()
    app.no_text("alive", 1)


def drags(app):
    x, y = middle(app, "press")
    app.cmd(f"touch down {x} {y}")
    app.wait_text("pressing")
    app.wait_text("long")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("let go")
    x, y = middle(app, "drag")
    app.cmd(f"touch down {x} {y}")
    app.cmd(f"touch move {x + 60} {y}")
    app.wait_text("pull 30 0")
    app.shot("drag")
    app.cmd(f"touch move {x + 80} {y}")
    time.sleep(300 / 1000)
    app.cmd(f"touch up {x + 80} {y}")
    app.wait_text("dragged 40 still true")
    app.wait_text("pull 0 0")
    app.cmd(f"swipe {x} {y} {x + 200} {y} 100")
    app.wait_text("dragged 100 on true")
    x, y = middle(app, "pinch")
    app.cmd(f"pinch {x} {y} 40 80")
    app.wait_text("scale 2.0")


def order(app):
    x, y = middle(app, "sequence")
    app.cmd(f"touch down {x} {y}")
    time.sleep(500 / 1000)
    app.cmd(f"touch move {x + 30} {y}")
    app.cmd(f"touch up {x + 30} {y}")
    app.wait_for("one after the other", lambda: any(n.text == "order 123e" for n in app.nodes()))


def scroll(app):
    x, y = middle(app, "row 1")
    top = app.find("row 1").rect[1]
    app.tap(x, y)
    app.wait_text("tapped row 1")
    app.cmd(f"drag {x} {y} {x} {y - 60} 400")
    app.settle()
    app.expect(app.find("row 1").rect[1] < top - 20, "rows with taps can be scrolled")
    app.wait_text("tapped row 1")


def says(app):
    app.tap_text("Close the box")
    app.wait_text("count 1")
    n = app.nodes()
    app.expect(any("Rating (3 of 5)" in str(x) for x in n), "the label and the value")
    app.expect(any("one, two" in str(x) for x in n), "the children in one")
    app.tap_text("act")
    app.wait_text("count 11")
    app.wait_for("the action", lambda: "acts: Add true" in app.log)
    app.wait_for("the traits", lambda: "hidden: true true" in app.log)


def drops(app):
    a, b = middle(app, "cargo")
    x, y = middle(app, "empty")
    app.cmd(f"touch down {a} {b}")
    time.sleep(800 / 1000)
    app.cmd(f"touch move {x} {y}")
    app.wait_text("over")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("got a crate")
    a, b = middle(app, "paint")
    x, y = middle(app, "bare")
    app.cmd(f"touch down {a} {b}")
    time.sleep(800 / 1000)
    app.cmd(f"touch move {x} {y}")
    app.cmd(f"touch up {x} {y}")
    app.wait_text("painted 2 1 4")
