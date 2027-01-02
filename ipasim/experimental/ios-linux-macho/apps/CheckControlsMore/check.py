"""Lists, transitions, animations, bars and text of UIKit that the other checks leave out: each page is opened by its name."""
import re
import time


def page(app, name):
    app.cmd("open checkmore://" + name)
    app.settle()


def said(app, start, text):
    return [s for s in app.log[start:] if text in s]


def alone(app, name):
    """A page that checks itself."""
    was = len(app.log)
    app.cmd("open checkmore://" + name)
    app.wait_for("the end", lambda: said(app, was, "done " + name), 30)
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))


def check(app):
    app.wait_text("page none")
    index(app)
    quiet(app)
    rows(app)
    alone(app, "Take")
    alone(app, "Frames")
    book(app)
    curl(app)
    chosen_tabs(app)
    icons(app)
    lines(app)
    own_text(app)
    formatting(app)
    alone(app, "Symbols")
    app.relaunch("--device", "iPad")
    app.wait_text("page none")
    groups(app)
    popover(app)


def two(app, points, hold=0):
    """Two fingers side by side along the points."""
    for i, (x, y) in enumerate(points):
        for f in (0, 1):
            app.cmd(f"touch {'move' if i else 'down'} {int(x + 40 * f)} {int(y)} {f + 1}")
        time.sleep(.03)
    time.sleep(hold)
    x, y = points[-1]
    for f in (0, 1):
        app.cmd(f"touch up {int(x + 40 * f)} {int(y)} {f + 1}")
    app.settle()


def path(a, b, n=8):
    return [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(n + 1)]


def middle(app, text, x=None):
    a, b, c, d = app.wait_text(text).rect
    return ((a + c) / 2 - 20 if x is None else x, (b + d) / 2)


def index(app):
    page(app, "Index")
    app.wait_text("A0")
    app.shot("index")
    w, h, *_ = app.pixels()
    was = len(app.log)
    # From one item on, and from the first one, where the delegate says no and the view scrolls instead.
    two(app, path(middle(app, "A5"), middle(app, "A10")))
    app.expect(said(app, was, "may begin 5 editing 0") and said(app, was, "began 5 editing 1"), f"the delegate is asked before editing: {app.log[was:]}")
    app.expect(said(app, was, "ended with 5 7 8 9 10"), f"what lies between, but for the one that may not be: {app.log[was:]}")
    was = len(app.log)
    two(app, path(middle(app, "A9"), middle(app, "A11")) + path(middle(app, "A11"), middle(app, "A10")))
    app.expect(said(app, was, "ended with 5 7 8"), f"from a selected one on they are taken out: {app.log[was:]}")
    was = len(app.log)
    top = app.wait_text("A8").rect[1]
    a = middle(app, "A0")
    two(app, path((a[0], a[1] + 0), (a[0], a[1] - 60)))
    app.expect(said(app, was, "may begin 0") and not said(app, was, "began"), f"it said no: {app.log[was:]}")
    app.expect(app.wait_text("A8").rect[1] < top, "and the view scrolls")
    letters = next(n for n in app.nodes() if n.desc.startswith("Section index")).rect
    app.expect(letters[2] == w, f"the letters are at the right edge: {letters}")
    was = len(app.log)
    app.tap((letters[0] + letters[2]) / 2, (letters[1] + letters[3]) / 2)
    app.expect(said(app, was, "index C 2"), f"the middle one: {app.log[was:]}")
    app.no_text("A0")
    app.expect(abs(app.wait_text("C0").rect[1] - letters[1]) < 40, f"at the top: {app.wait_text('C0').rect}, {letters}")


def quiet(app):
    page(app, "Quiet")
    was = len(app.log)
    two(app, path(middle(app, "A1"), middle(app, "A10")))
    app.expect(not said(app, was, "began") and not said(app, was, "ended"), f"nobody has asked for it: {app.log[was:]}")


def rows(app):
    page(app, "Rows")
    w, h, *_ = app.pixels()
    was = len(app.log)
    two(app, path(middle(app, "Row 2", 300), middle(app, "Row 5", 300)))
    app.expect(said(app, was, "began 2 editing 1") and said(app, was, "ended with 4: 2 3 4 5"), f"four rows: {app.log[was:]}")
    app.shot("rows")
    was = len(app.log)
    app.cmd(f"swipe 400 {int(h * .7)} 400 {int(h * .5)} 300")
    app.settle()
    app.expect(not said(app, was, "began"), "one finger does not select")
    app.no_text("Row 0")  # it scrolls
    was = len(app.log)
    two(app, path((300, h * .7), (300, h - 90)), hold=1)
    count = int(re.search(r"ended with (\d+)", "\n".join(app.log[was:]))[1])
    app.expect(count > 12, f"at the edge it scrolls by and goes on: {count}")


def near(a, b, off=30):
    return all(abs(x - y) <= off for x, y in zip(a, b))


def book(app):
    page(app, "Book")
    app.wait_text("leaf 0")
    w, h, *_ = app.pixels()
    under = app.pixel(w - 20, h - 60)
    was = len(app.log)
    y = int(h * .6)
    app.cmd(f"touch down {int(w * .9)} {y}")
    for i in range(1, 9):
        app.cmd(f"touch move {int(w * (.9 - .05 * i))} {y}")
        time.sleep(.03)
    app.settle()
    app.shot("book")
    # Four tenths of the way: the fold is at six tenths, and the back of the page reaches from two tenths to it.
    back, new = app.pixel(w * .4, h - 60), app.pixel(w * .9, h - 60)
    app.expect(near(app.pixel(w * .05, h - 60), under), "the page where it is flat")
    app.expect(min(back) > 200, f"its back is pale: {back}")
    app.expect(not near(new, under), f"the next page below: {new}")
    app.cmd(f"touch move {int(w * .8)} {y}")
    time.sleep(.2)
    app.cmd(f"touch up {int(w * .8)} {y}")
    app.wait_for("the page falls back", lambda: said(app, was, "did 0 from 0 now 0 children 1"))
    app.expect(near(app.pixel(w - 20, h - 60), under), "and is whole again")
    was = len(app.log)
    app.cmd(f"swipe {int(w * .9)} {y} {int(w * .3)} {y} 300")
    app.wait_for("the turn", lambda: said(app, was, "did 1 from 0 now 1 children 1"))
    app.expect(said(app, was, "will 1") and said(app, was, "leaf 1 appears") and said(app, was, "leaf 0 disappears"), f"in order: {app.log[was:]}")
    app.tap(w - 20, y)
    app.wait_for("a tap at the edge", lambda: said(app, was, "did 1 from 1 now 2 children 1"))
    app.tap(20, y)
    app.wait_for("and back", lambda: said(app, was, "did 1 from 2 now 1 children 1"))
    app.cmd("rotate landscape")
    app.settle()
    left, right = app.wait_text("leaf 0").rect, app.wait_text("leaf 1").rect
    w, h, *_ = app.pixels()
    app.expect(left[0] < w / 2 <= right[0], f"two pages beside each other: {left} {right}")
    was = len(app.log)
    app.cmd(f"touch down {int(w * .9)} {int(h * .5)}")
    for i in range(1, 7):
        app.cmd(f"touch move {int(w * (.9 - .05 * i))} {int(h * .5)}")
        time.sleep(.03)
    app.settle()
    app.shot("spread")
    app.cmd(f"touch move {int(w * .2)} {int(h * .5)}")
    app.cmd(f"touch up {int(w * .2)} {int(h * .5)}")
    app.wait_for("the turn", lambda: said(app, was, "did 1 from 0 1 now 2 3 children 2"))
    app.wait_text("leaf 3")
    app.cmd("rotate portrait")
    app.settle()
    app.wait_text("leaf 2")
    app.no_text("leaf 3")
    was = len(app.log)
    app.tap_text("Turn")
    app.wait_for("the app's own turn", lambda: said(app, was, "set 4"))
    app.wait_text("leaf 4")


def curl(app):
    page(app, "Curl")
    app.wait_text("Up")
    w, h, *_ = app.pixels()
    k = w / 402 if w % 402 == 0 else round(w / 400)
    top, low = (150 * k, 110 * k), (150 * k, 390 * k)
    app.expect(near(app.pixel(*top), (255, 0, 0)), "red at first")
    app.cmd("animscale 6")
    for name, before, after in (("Up", (255, 0, 0), (0, 0, 255)), ("Down", (0, 255, 0), (0, 0, 255))):
        was = len(app.log)
        app.cmd("tap-text " + name)
        app.wait_for("the middle", lambda: near(app.pixel(*top), before) and near(app.pixel(*low), after), 5)
        app.shot("curl-" + name.lower())
        app.wait_for("the end", lambda: said(app, was, "curled"))
    app.cmd("animscale 1")
    was = len(app.log)
    app.tap_text("Partly")
    app.wait_for("the end", lambda: said(app, was, "curled"))
    app.settle()
    app.shot("partly")
    app.wait_text("beneath")
    app.expect(near(app.pixel(150 * k, 130 * k), (0, 128, 0)) or near(app.pixel(150 * k, 130 * k), (0, 255, 0)), f"the page is still there above: {app.pixel(150 * k, 130 * k)}")
    app.expect(near(app.pixel(w - 20, h - 40), (255, 204, 0), 60), f"what is presented shows below: {app.pixel(w - 20, h - 40)}")
    was = len(app.log)
    app.tap(150 * k, 80 * k)
    app.wait_for("it comes down again", lambda: said(app, was, "curl page appears"))
    app.wait_for("what became of the page beneath", lambda: said(app, was, "beneath it "))
    app.expect(said(app, was, "beneath it 0"), "nothing holds the page that was presented")
    app.wait_text("Partly")


def drag(app, a, b):
    app.cmd(f"swipe {int(a[0])} {int(a[1])} {int(b[0])} {int(b[1])} 400")
    app.settle()


def center(node):
    a, b, c, d = node.rect
    return ((a + c) / 2, (b + d) / 2)


def low(app, text):
    """The one of this name that is lowest: in the bar."""
    app.wait_text(text)
    return center(max((n for n in app.nodes() if text in (n.text, n.desc)), key=lambda n: n.rect[1]))


def high(app, text):
    app.wait_text(text)
    return center(min((n for n in app.nodes() if text in (n.text, n.desc)), key=lambda n: n.rect[1]))


def chosen_tabs(app):
    page(app, "Tabs")
    app.tap_text("More")
    app.wait_text("Tab 6")
    was = len(app.log)
    app.tap_text("Edit")
    app.settle()
    app.expect(said(app, was, "will begin 0 1 2 4 5 6"), f"only those that may be moved: {app.log[was:]}")
    app.shot("tabs-choose")
    w = app.pixels()[0]
    # The list is still behind the page, with rows of the same names.
    five, six = (min((n for n in app.nodes() if name in (n.text, n.desc)), key=lambda n: abs(center(n)[0] - w * x))
                 for name, x in (("Tab 5", 1 / 8), ("Tab 6", 3 / 8)))
    drag(app, center(five), low(app, "Tab 1"))
    drag(app, low(app, "Tab 0"), low(app, "Tab 2"))
    drag(app, center(six), low(app, "Tab 3"))  # which stays where it is
    app.shot("tabs-chosen")
    app.tap_text("Done")
    app.wait_for("the end", lambda: said(app, was, "did end"))
    app.expect(said(app, was, "will end 2 5 0 3 4 1 6 changed 1") and said(app, was, "did end 2 5 0 3 4 1 6 changed 1"), f"the new order: {app.log[was:]}")
    app.settle()
    app.tap_text("Tab 1")  # in the list now
    app.wait_text("content 1")
    app.tap(*low(app, "Tab 5"))
    app.wait_text("content 5")
    page(app, "OwnBar")
    was = len(app.log)
    app.tap_text("Choose")
    app.wait_for("the page", lambda: said(app, was, "bar did begin 4"))
    app.expect(said(app, was, "bar will begin 4"), f"{app.log[was:]}")
    drag(app, high(app, "Item 3"), low(app, "Item 0"))
    app.tap_text("Done")
    app.wait_for("the end", lambda: said(app, was, "bar did end"))
    app.expect(said(app, was, "bar will end Item 3,Item 1,Item 2 changed 1 selected (null)"), f"the selected one went: {app.log[was:]}")


def groups(app):
    page(app, "Groups")
    for shown in ("Fix", "Move", "Opt", "Own"):
        app.wait_text(shown)
    app.no_text("Extra")
    order = lambda *names: sorted(names, key=lambda t: high(app, t)[0])
    app.expect(order("Fix", "Move", "Opt") == ["Move", "Fix", "Opt"], "as the app has them")
    app.tap_text("More")
    app.tap_text("Customize Toolbar")
    app.settle()
    app.shot("groups")
    handles = [center(n) for n in app.nodes() if n.desc.startswith("Reorder")]
    app.expect(len(handles) == 3, f"the fixed one is not in the list: {handles}")
    drag(app, handles[0], (handles[0][0], handles[1][1] + 10))
    app.expect(order("Fix", "Move", "Opt") == ["Opt", "Fix", "Move"], f"the two have changed places round the fixed one: {order('Fix', 'Move', 'Opt')}")
    app.tap(*center(next(n for n in app.nodes() if n.desc.startswith("Insert"))))
    app.settle()
    app.shot("groups-in")
    app.expect(order("Fix", "Move", "Opt", "Extra") == ["Opt", "Fix", "Move", "Extra"], "it is in the bar")
    app.tap_text("Done")
    app.settle()
    was = len(app.log)
    app.tap_text("Extra")
    app.wait_for("the action", lambda: said(app, was, "did Extra"))
    app.relaunch("--device", "iPad")
    page(app, "Groups")
    app.expect(order("Fix", "Move", "Opt", "Extra") == ["Opt", "Fix", "Move", "Extra"], "and is there after a new start")
    app.tap_text("More")
    app.tap_text("Customize Toolbar")
    app.tap_text("Reset")
    app.tap_text("Done")
    app.settle()
    app.no_text("Extra")
    app.expect(order("Fix", "Move", "Opt") == ["Move", "Fix", "Opt"], "as the app has them again")


def icons(app):
    was = len(app.log)
    page(app, "Icons")
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    app.shot("icons")
    w, h, *_ = app.pixels()
    k = w / 402 if w % 402 == 0 else round(w / 400)
    def right(y, color):
        """How far from the right edge the picture is in this bar."""
        return next((w - x for x in range(w - 1, w // 2, -2) if near(app.pixel(x, y * k), color)), 0) / k
    first, second, third = right(128, (0, 255, 0)), right(188, (0, 255, 0)), right(248, (255, 0, 0))
    app.expect(first > 0 and abs(second - first - 50) < 2, f"the app's picture, moved in the second: {first} {second}")
    app.expect(third > 50, f"the bookmark's: {third}")
    app.tap_text("Alert")
    app.settle()
    app.shot("alert")
    a, b, c, d = app.wait_text("Pictured").rect
    app.expect(near(app.pixel((a + c) // 2, b - 14 * k), (0, 0, 255)) and near(app.pixel((a + c) // 2 - 110 * k, b - 14 * k), (0, 0, 255)),
               "the picture is over the title, as wide as it may be")
    app.tap_text("Fine")
    app.settle()


def popover(app):
    page(app, "Popover")
    was = len(app.log)
    app.tap_text("Open")
    app.wait_text("in the bubble")
    app.settle()
    app.shot("popover")
    app.expect(said(app, was, "visible 1"), f"{app.log[was:]}")
    app.tap_text("Beside")
    app.wait_for("the view that gets its taps", lambda: said(app, was, "beside"))
    app.wait_text("in the bubble")
    w, h, *_ = app.pixels()
    app.tap(w - 20, h - 40)
    app.wait_for("the question", lambda: said(app, was, "should close, direction 1"))
    app.settle()
    app.wait_text("in the bubble")
    app.tap(w - 20, h - 40)
    app.no_text("in the bubble")
    app.wait_for("the news", lambda: said(app, was, "did close 0"))
    was = len(app.log)
    app.tap_text("Open")
    app.wait_text("in the bubble")
    app.settle()
    app.tap_text("Close it")
    app.no_text("in the bubble")
    app.expect(said(app, was, "visible 0") and not said(app, was, "should") and not said(app, was, "did close"), f"it is told of the user only: {app.log[was:]}")
    was = len(app.log)
    app.tap_text("Open")
    app.wait_text("in the bubble")
    app.settle()
    app.tap_text("Again")  # from another place, while it is there
    app.wait_for("it is there again", lambda: said(app, was, "again 1 there 1"))
    app.settle()
    app.tap_text("Leave")  # the content dismisses itself
    app.wait_for("the end of it", lambda: said(app, was, "left "))
    app.expect(said(app, was, "left 0"), f"it is not visible: {app.log[was:]}")
    app.no_text("in the bubble")


def lines(app):
    page(app, "Lines")
    title = "A title which is so long that it takes several lines in every menu there is on a phone"
    height = lambda: (lambda r: r[3] - r[1])(app.wait_text(title).rect)
    app.tap_text("All lines")
    app.settle()
    whole = height()
    app.shot("lines")
    app.tap_text("Short")
    app.settle()
    app.tap_text("One line")
    app.settle()
    app.expect(height() * 2 < whole, f"one line of it: {height()} {whole}")
    app.tap_text("Short")
    app.settle()


def own_text(app):
    page(app, "OwnText")
    w, h, *_ = app.pixels()
    k = w / 402 if w % 402 == 0 else round(w / 400)
    at = lambda letter, y=232: ((40 + 20 * letter) * k, y * k)
    def after(what, text):
        was = len(app.log)
        what()
        app.wait_for(text, lambda: said(app, was, text))
        app.settle()
    tint = lambda x, y: (lambda c: c[2] > c[0] + 60)(app.pixel(x * k, y * k))
    after(lambda: app.tap(*at(7)), "chosen 7 7")
    app.shot("own-caret")
    app.cmd("type x")
    app.settle()
    # A second tap at the caret brings the menu, with the app's own entry.
    time.sleep(.6)
    app.tap(*at(8))
    app.wait_text("Shout")
    after(lambda: app.tap_text("Shout"), "shouted")
    page(app, "OwnText")
    x, y = at(6)
    was = len(app.log)
    app.cmd(f"tap {int(x)} {int(y)}")
    app.cmd(f"tap {int(x)} {int(y)}")
    app.wait_for("the word", lambda: said(app, was, "chosen 5 10"))
    app.settle()
    app.shot("own-word")
    app.expect(tint(40 + 100, 200 + 13) and tint(40 + 200, 200 + 51), "a handle at each end")
    after(lambda: app.tap_text("Copy"), "copied words")
    app.expect(tint(40 + 200, 200 + 51), "which stay")
    a, b = (240 * k, 251 * k), (300 * k, 251 * k)
    after(lambda: app.cmd(f"swipe {int(a[0])} {int(a[1])} {int(b[0])} {int(b[1])} 400"), "chosen 5 13")
    a, b = (140 * k, 213 * k), (80 * k, 213 * k)
    after(lambda: app.cmd(f"swipe {int(a[0])} {int(a[1])} {int(b[0])} {int(b[1])} 400"), "chosen 2 13")
    # In text that is only to be read a long press chooses a word, and the finger takes in more.
    x, y = at(1, 432)
    was = len(app.log)
    app.cmd(f"touch down {int(x)} {int(y)}")
    app.wait_for("the word", lambda: said(app, was, "chosen 0 4"))
    app.cmd(f"touch move {int(at(7)[0])} {int(y)}")
    app.wait_for("more", lambda: said(app, was, "chosen 0 7"))
    app.cmd(f"touch up {int(at(7)[0])} {int(y)}")
    app.wait_text("Copy")
    after(lambda: app.tap_text("Copy"), "copied some wo")


def formatting(app):
    was = len(app.log)
    page(app, "Format")
    app.tap_text("Format it")
    app.settle()
    app.shot("format")
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    def change(name, *texts):
        was = len(app.log)
        app.tap_text(name)
        for text in texts:
            app.wait_for(text, lambda: said(app, was, text))
        app.settle()
    change("Bold", "change RemoveBoldChangeType")
    change("Bold", "change SetBoldChangeType")
    change("Italic", "change SetItalicChangeType")
    change("Underline", "change RemoveUnderlineChangeType")
    change("Strikethrough", "change SetStrikethroughChangeType")
    change("Font Size +", "change FontSizeChangeType number 21")
    app.wait_text("Font Size: 21")
    change("Font Size −", "number 20")
    change("TextAlignmentCenter", "change TextAlignmentChangeType number (null) alignment 1")
    app.shot("format-changed")
    change("Text Color", "asked for the colors, red 1")
    app.wait_text("Colors")
    app.shot("format-colors")
    w, h, *_ = app.pixels()
    red = app.wait_text("Red").rect
    was = len(app.log)
    app.tap(w // 2, red[1] - 60)  # in the squares of colors above the sliders
    app.wait_for("the color", lambda: said(app, was, "change TextColorChangeType") and said(app, was, "color 1"))
    app.expect(not said(app, was, "formatting finished"), "the page is only covered")
    app.tap_text("Close")
    app.settle()
    app.no_text("Colors")
    change("Close", "formatting finished")
    app.wait_text("Format it")
    app.tap_text("All of it")
    app.settle()
    app.shot("format-all")
    change("Heading", "style head")
    change("Font Size +", "change IncreaseFontSizeChangeType")
    change("TextListDisc", "list TextListDisc")
    change("TextListDisc", "change TextListChangeType number (null) alignment 4 list (null)")
    change("Indentation −", "change DecreaseIndentationChangeType")
    change("Line Height +", "change LineHeightPointSizeChangeType")
    change("HighlightMint", "highlight HighlightMint")
    was = len(app.log)
    app.cmd("swipe %d %d %d %d 300" % (w // 2, h * .8, w // 2, h * .6))
    app.settle()
    change("TextAlignmentJustified", "alignment 3")
    app.tap_text("Close")
    app.settle()
