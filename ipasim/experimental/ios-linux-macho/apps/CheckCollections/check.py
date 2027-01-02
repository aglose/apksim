"""CheckCollections: assertions in the app, then fingers on its demos: a grid, a section of pages, and a list."""
import re
import time


def said(app, since):
    """What the demos printed after the first `since` lines."""
    return [s for s in app.log[since:] if not s.startswith("[")]


def wait_said(app, since, line, seconds=10):
    app.wait_for(f"the line {line!r}", lambda: line in said(app, since), seconds)


def where(app, text):
    return app.wait_text(text).rect


def drag(app, path, hold=0.8, pause=0.05):
    """Rests on the first point, goes over the others and lets go at the last."""
    (x, y), *others = path
    app.cmd(f"touch down {x} {y}")
    time.sleep(hold)
    for a, b in others:
        for k in range(1, 6):
            app.cmd(f"touch move {x + (a - x) * k // 5} {y + (b - y) * k // 5}")
            time.sleep(pause)
        x, y = a, b
    app.cmd(f"touch up {x} {y}")
    app.settle()


def grid(app):
    # 390 or so wide: three cells of 90, 10 from the sides.
    a, b = where(app, "a0"), where(app, "a1")
    app.expect(a[0] == 20 and a[2] - a[0] == 180 and a[3] - a[1] == 120, f"the first cell is at {a}")
    n = len(app.log)
    app.tap_text("a0")
    wait_said(app, n, "unlit 0.0")
    want = ["may light 0.0", "lit 0.0", "may select 0.0", "selected 0.0", "unlit 0.0"]
    app.expect(said(app, n) == want, f"a tap said {said(app, n)}")
    n = len(app.log)
    app.tap_text("a1")
    wait_said(app, n, "unlit 0.1")
    want = ["may light 0.1", "lit 0.1", "may select 0.1", "deselected 0.0", "selected 0.1", "unlit 0.1"]
    app.expect(said(app, n) == want, f"the next tap said {said(app, n)}")
    # A selected cell shows its other background.
    orange = app.pixel(b[0] + 12, b[1] + 12)
    app.expect(orange[0] > 200 and orange[2] < 80, f"the selected cell is {orange}")
    n = len(app.log)
    app.tap_text("a2")  # the delegate says no
    wait_said(app, n, "unlit 0.2")
    app.expect("selected 0.2" not in said(app, n) and "deselected 0.1" not in said(app, n), f"said {said(app, n)}")

    # A drag scrolls and selects nothing.
    n = len(app.log)
    app.cmd("swipe 300 1200 300 700 300")
    app.settle()
    app.expect(not app.find("a0"), "the grid did not scroll")
    app.expect(not any("selected" in s for s in said(app, n)), f"a swipe said {said(app, n)}")
    for _ in range(8):
        app.cmd("swipe 300 500 300 1400 200")
        app.settle()
        if app.find("a0"):
            break

    # Held, an item follows the finger, and the others make room.
    a, b = where(app, "a0"), where(app, "a4")
    n = len(app.log)
    drag(app, [((a[0] + a[2]) // 2, (a[1] + a[3]) // 2), ((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)])
    wait_said(app, n, "moved 0.0 to 0.4")
    app.expect(where(app, "a0") == b, f"a0 is at {where(app, 'a0')}, not {b}")
    app.expect(where(app, "a1") == a, f"a1 is at {where(app, 'a1')}, not {a}")
    app.shot("grid")


def pages(app):
    app.tap_text("Pages")
    first = where(app, "a0")
    width = where(app, "b2")[2] + 8  # the last of a row, 4 from the edge
    app.expect(abs(first[0] + first[2] - width) <= 2, f"the first page is not in the middle: {first} of {width}")
    top = where(app, "b0")
    app.cmd("swipe 600 300 400 300 150")
    app.settle()
    second = where(app, "a1")
    app.expect(abs(second[0] - first[0]) <= 1, f"the second page is at {second}, the first was at {first}")
    app.expect(where(app, "b0") == top, "the grid below moved too")
    app.shot("pages")
    app.cmd("swipe 400 1300 400 700 300")
    app.settle()
    app.expect(not app.find("a1") and app.find("b14"), "the pages did not go away with the grid")


def rows(app):
    app.tap_text("List")
    app.wait_text("Seeds")
    app.expect(not app.find("Apples"), "the outline is open already")
    app.tap_text("Expand")
    apples, fruit = where(app, "Apples"), where(app, "Fruit")
    app.expect(apples[0] - fruit[0] == 20, f"Apples is not indented by 10 points: {apples}, {fruit}")
    n = len(app.log)
    app.tap_text("Apples")
    wait_said(app, n, "chose Apples")

    # Swiped a little the buttons stay; tapped, they act.
    y = where(app, "Nuts")[1] + 15
    app.cmd(f"swipe 600 {y} 420 {y} 300")
    app.settle()
    app.wait_text("Delete")
    app.shot("swiped")
    n = len(app.log)
    app.tap_text("Delete")
    wait_said(app, n, "Delete Nuts")
    app.no_text("Nuts")
    y = where(app, "Roots")[1] + 15
    n = len(app.log)
    app.cmd(f"swipe 100 {y} 740 {y} 400")  # all the way
    wait_said(app, n, "Flag Roots")
    app.no_text("Flag")

    # Held: the menu.
    x, y = where(app, "Pears")[:2]
    n = len(app.log)
    app.cmd(f"touch down {x + 20} {y + 15}")
    app.wait_text("Eat")
    app.cmd(f"touch up {x + 20} {y + 15}")
    app.settle()
    app.tap_text("Eat")
    wait_said(app, n, "ate Pears")
    app.expect(not any(s.startswith("chose") for s in said(app, n)), f"said {said(app, n)}")

    app.tap_text("Edit")
    app.wait_text("Remove")
    grips = sorted(n.rect for n in app.nodes() if n.desc == "Reorder")
    app.expect(len(grips) == 6, f"{len(grips)} rows can be moved")
    grips.sort(key=lambda r: r[1])
    x = (grips[0][0] + grips[0][2]) // 2
    n = len(app.log)
    app.shot("editing")
    drag(app, [(x, (grips[3][1] + grips[3][3]) // 2), (x, (grips[0][1] + grips[0][3]) // 2)], hold=0.1)
    wait_said(app, n, "order Roots Fruit Apples Pears Leaves Seeds")
    app.tap_text("Done")
    app.no_text("Remove")


def check(app):
    last = app.wait_for("the result", lambda: next((s for s in app.log if re.fullmatch(r"\d+ checks, \d+ failed", s)), None), 90)
    app.expect(last.endswith(" 0 failed"), "\n".join(s for s in app.log if s.startswith("FAIL")) or last)
    app.settle()
    grid(app)
    pages(app)
    rows(app)
