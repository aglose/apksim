"""Previews of drags, items dropped between the rows of a List, tabs that carry, take and show something, springs, menus that stay, symbols that go."""
import time

SECONDS = 90


def middle(app, text):
    a, b, c, d = app.wait_text(text).rect
    return int((a + c) / 2), int((b + d) / 2)


def lift(app, text):
    app.settle()
    x, y = middle(app, text)
    app.cmd(f"touch down {x} {y}")
    time.sleep(0.8)
    return x, y


def drop(app, x, y):
    app.cmd(f"touch move {x} {y}")
    app.settle()
    app.cmd(f"touch up {x} {y}")


def check(app):
    app.wait_text("rows one two three, words alpha beta")
    previews(app)
    between(app)
    tabs(app)
    springs(app)
    more(app)


def previews(app):
    """Documented: the preview is centered over the source."""
    x, y = lift(app, "box")
    at = middle(app, "lifted preview")
    app.expect(abs(at[0] - x) < 3 and abs(at[1] - y) < 3, f"the preview at {at}, the source at {x},{y}")
    app.cmd(f"touch move {x + 40} {y + 60}")
    app.settle()
    now = middle(app, "lifted preview")
    app.expect(abs(now[0] - at[0] - 40) < 3 and abs(now[1] - at[1] - 60) < 3, f"it goes with the finger: {now}")
    app.shot("preview")
    app.cmd(f"touch up {x + 40} {y + 60}")
    app.no_text("lifted preview")
    app.wait_text("taken nothing")
    x, y = lift(app, "plain")
    app.no_text("lifted preview")
    app.cmd(f"touch up {x} {y}")
    x, y = lift(app, "both")  # it would take what it is itself
    app.cmd(f"touch up {x} {y}")
    app.settle()
    app.wait_text("taken nothing")
    lift(app, "plain")
    drop(app, *middle(app, "both"))
    app.wait_text("taken by both: plainly")


def between(app):
    def edge(text, below):
        a, b, c, d = app.wait_text(text).rect
        return int((a + c) / 2), int(d + 4 if below else b - 4)

    lift(app, "box")
    drop(app, *edge("two", False))
    app.wait_text("rows one boxed two three, words alpha beta")
    lift(app, "plain")
    drop(app, *edge("three", True))
    app.wait_text("rows one boxed two three plainly, words alpha beta")
    lift(app, "sack")
    app.wait_text("sack preview")
    drop(app, *edge("beta", False))
    said = "rows one boxed two three plainly, words alpha sacked beta"
    app.wait_text(said)
    # The line where they would go is gone when the finger has left the rows
    a, b, c, d = app.wait_text("two").rect
    before = rows(app, b - 20, d + 20)
    x, y = lift(app, "box")
    app.cmd(f"touch move {(a + c) // 2} {b - 4}")
    app.settle()
    app.expect(rows(app, b - 20, d + 20) != before, "no line between the rows")
    drop(app, 10, middle(app, "Pop")[1])
    app.no_text("lifted preview")
    app.settle()
    app.expect(rows(app, b - 20, d + 20) == before, "the line is still there")
    # Rows that are under the tabs, or above the edge of the list, take nothing
    lift(app, "box")
    drop(app, *middle(app, "Coin"))
    app.no_text("lifted preview")
    list_top = app.wait_text("one").rect[1]
    app.cmd(f"swipe 400 {list_top + 300} 400 {list_top + 60} 600")
    app.settle()
    x, y = middle(app, "Pop")
    lift(app, "box")
    drop(app, 10, y)
    app.no_text("lifted preview")
    app.wait_text(said)
    app.wait_text("taken by both: plainly")
    # Which row of the outer ForEach, not of the inner one
    for _ in range(6):
        n = next((n for n in app.nodes() if n.text == "blue"), None)
        if n and n.rect[3] < middle(app, "Coin")[1] - 120:
            break
        app.cmd(f"swipe 400 {list_top + 300} 400 {list_top + 100} 600")
        app.settle()
    lift(app, "plain")
    drop(app, *edge("blue", False))
    app.wait_text("taken at 1")
    lift(app, "plain")
    drop(app, *edge("blue", True))
    app.wait_text("taken at 2")


def rows(app, top, bottom):
    """The pixels between two heights."""
    width, height, size, all = app.pixels()
    return [bytes(r) for r in all[int(top):int(bottom)]]


def tabs(app):
    lift(app, "box")
    drop(app, *middle(app, "Bag"))
    app.wait_text("taken boxed")
    lift(app, "Coin")
    drop(app, *middle(app, "Bag"))
    app.wait_text("taken coin")
    app.tap_text("Pop")
    a, b, c, d = app.wait_text("from the tab").rect
    x, y = middle(app, "Coin")
    app.expect(d < y and abs((a + c) / 2 - x) < 140, "the popover is above its tab")
    app.shot("tab-popover")
    app.tap(20, 200)
    app.no_text("from the tab")
    app.tap_text("Bag")  # what lies over the button leaves it its touches
    app.wait_text("the bag")
    app.tap_text("Coin")
    app.wait_text("the coin")


def springs(app):
    """Documented: a view that is enabled for it is activated when a drag pauses on top of it."""
    app.tap_text("Rows")
    lift(app, "box")
    x, y = middle(app, "stiff 0")
    app.cmd(f"touch move {x} {y}")
    time.sleep(1.2)
    app.wait_text("stiff 0")
    x, y = middle(app, "spring 0")
    app.cmd(f"touch move {x} {y}")
    app.wait_text("spring 1")
    time.sleep(1.2)
    app.wait_text("spring 1")
    x, y = middle(app, "More")
    app.cmd(f"touch move {x} {y}")
    drop(app, *middle(app, "empty"))  # on the page of that tab
    app.wait_text("got boxed")


def more(app):
    app.wait_text("count 0")
    app.tap_text("Menu")
    app.tap_text("Add")
    app.wait_text("count 1")
    app.tap_text("Add")
    app.wait_text("count 2")
    app.tap_text("Add and close")
    app.wait_text("count 12")
    app.no_text("Add and close")
    app.tap_text("Menu")
    app.tap_text("Submenu")
    app.tap_text("Hold")
    app.wait_text("count 112")
    app.tap_text("Let go")
    app.wait_text("count 1,112")
    app.no_text("Let go")
    app.tap_text("Toggle")
    app.no_text("label")
    app.tap_text("Toggle")
    app.wait_text("label")
