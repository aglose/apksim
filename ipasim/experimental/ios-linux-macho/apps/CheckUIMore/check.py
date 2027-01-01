"""What the other checks of SwiftUI leave out: each page is opened by its name."""
import re
import time


def page(app, name):
    app.cmd("open checkuimore://" + name)
    app.settle()


def check(app):
    app.wait_text("page none")
    cells(app)
    grid(app)
    fields(app)
    chat(app)
    keyboard(app)
    scopes(app)
    effects(app)
    keys(app)
    rows(app)
    offered(app)
    menus(app)
    title(app)
    sets(app)
    suggestions(app)
    phases(app)
    focused(app)
    typing(app)
    scoped(app)
    unseen(app)
    providers(app)
    leaving(app)
    files(app)
    documents(app)
    split(app)


def said(app, line):
    app.wait_for(line, lambda: [s for s in app.log if s.strip() == line])


def top(app, text):
    return app.wait_text(text).rect[1]


def height(app, role, text):
    """Of the cell that has the text."""
    r = app.wait_text(text).rect
    return next(n.rect[3] - n.rect[1] for n in app.nodes() if role in n.role and n.rect[1] <= r[1] and n.rect[3] >= r[3])


def cells(app):
    page(app, "Cells")
    said(app, "red true")
    said(app, "half blue true")
    said(app, "by scheme 0.0 1.0")
    app.shot("cells")
    app.expect(abs(height(app, "Cell", "row 0") - 88) <= 4, f"a small row is {height(app, 'Cell', 'row 0')} high, not 44 points")
    app.expect(abs(height(app, "Cell", "tall") - 160) <= 4 and abs(height(app, "Cell", "least") - 140) <= 4, "the heights that the content wants")
    was = top(app, "row 1")
    app.tap_text("row 0")
    app.wait_text("more of 0")
    app.settle()
    app.expect(top(app, "row 1") - was > 150, "a row grows with its content")
    app.tap_text("row 0")
    app.no_text("more of 0")
    app.settle()
    app.expect(top(app, "row 1") == was, "and gets small again")
    app.tap_text("tall")
    said(app, "selected 2")
    app.wait_text("marks 1")


def grid(app):
    page(app, "Grid")
    app.wait_text("row 2")
    app.shot("grid")
    was = top(app, "row 1")
    app.tap_text("row 0")
    app.wait_text("more of 0")
    app.settle()
    app.expect(top(app, "row 1") - was > 150, "a cell grows with its content")


def named(app, identifier):
    return next(n for n in app.nodes() if n.id == identifier)


def fields(app):
    page(app, "Fields")
    app.tap_text("open fields")
    app.wait_text("vertical text")
    app.settle()
    app.shot("fields")
    scale = named(app, "editor").rect[3] - named(app, "editor").rect[1]  # of 60 points
    line = (named(app, "note").rect[3] - named(app, "note").rect[1])
    few = (named(app, "few").rect[3] - named(app, "few").rect[1])
    app.expect(abs(few - 3 * line) < line / 2, f"three lines at least: {few}, one is {line}")
    bordered = named(app, "bordered").rect
    app.expect(bordered[3] - bordered[1] > line * 1.4, f"a field with a border is higher than its line: {bordered}")
    for i in ("note", "empty", "few", "editor"):
        x1, y1, x2, y2 = named(app, i).rect
        app.expect(ink(app, x1, y1, x2, y1 + min(line, y2 - y1)), f"the words of {i} are not where the field is")


def ink(app, x1, y1, x2, y2):
    """Is there anything but the background?"""
    return len(set(app.region(x1, y1, x2, y2))) > 3


def chat(app):
    page(app, "Chat")
    app.tap_text("to end")
    app.wait_text("line 39")
    app.tap_text("to 5")
    app.wait_text("line 5")
    app.settle()
    bar = 60 * app.pixels()[0] / 402 * 2
    app.expect(0 < top(app, "line 5") < bar * 1.5 and top(app, "line 4") < top(app, "line 5"), f"line 5 is at the top: {top(app, 'line 5')}")
    app.tap_text("message")
    app.settle()
    app.shot("chat")
    app.type("one")
    app.cmd("key ENTER")
    app.wait_text("said one")
    app.settle()
    app.type("two")
    app.cmd("key ENTER")
    app.wait_text("said two")
    bar, last = app.wait_text("to end").rect, app.wait_text("said two").rect
    app.expect(last[3] <= bar[1], f"the last line is above the bar: {last}, {bar}")
    up = bar[1]
    app.tap_text("done")
    app.settle()
    app.expect(top(app, "to end") > up + 300, "the bar goes down with the keyboard")


def keyboard(app):
    page(app, "Bottom")
    was = top(app, "low field")
    title = top(app, "at top")
    app.tap_text("low field")
    app.settle()
    app.expect(was - top(app, "low field") > 400, "a page makes room for the keyboard")
    app.expect(top(app, "at top") == title, "from below only")
    app.tap_text("leave")
    app.settle()
    app.expect(top(app, "low field") == was, "and takes it back")
    page(app, "Ignores")
    app.tap_text("low field")
    app.settle()
    app.expect(top(app, "low field") == was, "ignoresSafeArea(.keyboard)")
    app.tap_text("leave")
    page(app, "Long")
    app.settle()
    low = max((n for n in app.nodes() if (n.text or n.desc).startswith("field ")), key=lambda n: n.rect[3] if n.rect[3] < 1600 else 0)
    name = low.text or low.desc
    app.tap_node(low)
    app.settle()
    app.shot("long")
    app.expect(top(app, name) < was - 400, f"{name} scrolls out from under the keyboard")


def scopes(app):
    page(app, "Scopes")
    app.tap_text("Search")
    app.tap_text("kind new")
    app.wait_text("scope new")


def across(app, y, like):
    """From where to where a line of the screen has such a color."""
    w, h, ch, rows = app.pixels()
    hits = [x for x in range(w) if like(*rows[y][x * ch:x * ch + 3])]
    return (hits[0], hits[-1]) if hits else (0, 0)


def effects(app):
    page(app, "Effects")
    app.wait_text("same 1")
    app.shot("effects")
    scale = app.pixels()[0] / 402
    names = {n.id: n.rect for n in app.nodes() if n.id}
    shake = app.wait_text("shake").rect
    y = int(shake[1] - 40 * scale - 60 * scale), int(shake[1] - 40 * scale)

    def red(r, g, b):
        return r > 200 and g < 100 and b < 100

    def orange(r, g, b):
        return r > 220 and 100 < g < 180 and b < 90
    before = across(app, y[0], red)
    blue = across(app, y[1], lambda r, g, b: b > 200 and r < 100)
    app.expect(before[1] > before[0] and abs(blue[0] - before[0] - 50 * scale) < 4, f"an effect of the app's own: {before}, {blue}")
    app.tap_text("shake")
    app.settle()
    app.expect(abs(across(app, y[0], red)[0] - before[0] - 50 * scale) < 4, "and moves with its value")
    wide = app.wait_text("wide").rect
    a = across(app, int((wide[1] + wide[3]) / 2 + 10 * scale), orange)
    app.expect(abs(a[1] - a[0] - 30 * scale) < 4, f"a layer from a preference: {a}")
    heart = names["heart"]
    app.expect(len(app.region(*heart)) > 5, "the heart is there")
    app.tap_text("bounce")
    app.settle()
    app.shot("bounced")
    app.expect(len(app.region(*heart)) == 1, "a symbol that has disappeared")


def keys(app):
    page(app, "Keys")
    for line in ("pixel right, undo there", "weight none, contrast standard, dim false", "plain false, voice false, shapes false, prominence standard",
                 "calendar true, zone true", "zone 7,200", "02:00", "1 year, 1 month", "-3 months",
                 "widget in color", "widget accented", "2 items", "1 box left", "3 boxes left"):
        app.wait_text(line)


def phases(app):
    page(app, "Phases")
    app.cmd("home")
    said(app, "phase inactive")
    said(app, "phase background")
    app.cmd("resume")
    said(app, "phase active")
    phases = [s.strip()[6:] for s in app.log if s.startswith("phase ")]
    app.expect(phases == ["inactive", "background", "inactive", "active"], f"each phase is seen: {phases}")


def press(app, n):
    """A long press."""
    x, y = (n.rect[0] + n.rect[2]) // 2, (n.rect[1] + n.rect[3]) // 2
    app.cmd(f"touch down {x} {y}")
    time.sleep(1.2)
    app.cmd(f"touch up {x} {y}")
    app.settle()


def rows(app):
    page(app, "Rows")
    app.tap_text("row 1")
    app.wait_text("first row 1!")
    app.tap_text("edit")
    app.settle()
    app.tap_node(next(n for n in app.nodes() if n.desc == "Remove"))
    app.settle()
    app.tap_text("Delete")
    app.wait_text("all 2 3 4")
    app.settle()
    first, last = [n.rect for n in app.nodes() if n.desc == "Reorder"][::2]
    x, y = (first[0] + first[2]) // 2, (first[1] + first[3]) // 2
    app.cmd(f"touch down {x} {y}")
    for k in range(1, 9):
        app.cmd(f"touch move {x} {y + (last[3] - y) * k // 8}")
        time.sleep(0.05)
    app.cmd(f"touch up {x} {last[3]}")
    app.wait_text("all 3 4 2")


def offered(app):
    page(app, "Offered")
    app.wait_text("offered 1")
    app.tap_text("more")
    app.wait_text("offered 2")
    app.settle()
    runs = app.log.count("offered body")
    app.expect(runs <= 6, f"a value that is the same tells nobody: {runs} bodies")


def menus(app):
    page(app, "Menus")
    app.tap_text("row c")
    app.wait_text("done open c")
    press(app, app.wait_text("row c"))
    app.tap_text("Mark")
    app.wait_text("done mark c")
    app.tap_text("choose two")
    app.settle()
    press(app, app.wait_text("row a"))
    app.tap_text("Mark")
    app.wait_text("done mark ab")


def title(app):
    page(app, "Title")
    app.wait_text("one")
    app.tap_text("Plan")
    app.tap_text("Rename")
    app.wait_text("page of Other")
    app.settle()
    app.shot("title")
    app.wait_text("Other")


def sets(app):
    page(app, "Sets")
    app.wait_text("sets")
    app.shot("sets")
    w, h, ch, all_rows = app.pixels()
    scale, below, x = w / 393, app.wait_text("sets").rect[1], w / 2

    def there(shape, dx, dy):
        """Is the shape red at this place, from its middle?"""
        y = below - (3 - shape) * 120 * scale - 70 * scale + dy * scale
        r, g, b = all_rows[int(y)][int(x + dx * scale) * ch:int(x + dx * scale) * ch + 3]
        return r > 200 and g < 100
    for shape, inside, outside in ((0, [(-40, 0), (0, 40)], [(0, 0), (-20, 20)]), (1, [(0, 0), (20, 0)], [(-40, 0), (40, 0)]),
                                   (2, [(-40, 40), (40, -40), (-40, -40)], [(40, 40)]), (3, [(40, 40), (-40, 40), (40, -40)], [(-40, -40)])):
        app.expect(all(there(shape, *p) for p in inside) and not any(there(shape, *p) for p in outside), f"shape {shape}")


def suggestions(app):
    page(app, "Suggest")
    app.tap_text("Search")
    app.tap_text("Apple")
    app.wait_text("text apple")


def focused(app):
    page(app, "Focused")
    app.wait_text("box off")
    app.wait_text("waits")
    app.tap_text("focus")
    app.wait_text("box on")
    app.wait_text("focused")
    for key, text in (("SPACE", "space"), ("7", "digit 7 up"), ("UP", "move up"), ("LEFT", "move left"), ("DEL", "delete"), ("a meta", "all")):
        app.cmd("key " + key)
        app.wait_text("last " + text)
    app.cmd("key c meta")
    app.settle()
    app.cmd("key v meta")
    app.wait_text("items <one,two,one>")  # the validator leaves out the other one
    app.cmd("key x meta")
    app.wait_text("items <>")
    app.settle()
    app.cmd("key v meta")
    app.wait_text("items <one,one>")  # what was cut, without the other one again
    app.cmd("key j meta")
    app.cmd("key j meta")
    app.cmd("key b meta")
    app.wait_text("jumps 1")
    app.tap_text("word")
    app.wait_text("box off")
    for key in "axb":
        app.cmd("key " + key)
    app.wait_text("ab")
    app.wait_text("last no x")


def typing(app):
    page(app, "Typing")
    # Keys that edit belong to the field, though the view around has commands for them.
    app.tap_text("word")
    for key in ("a", "b", "LEFT", "DEL"):
        app.cmd("key " + key)
    app.wait_text("typed <b> <>")
    app.wait_text("last nothing")
    app.tap_node([n for n in app.nodes() if n.role == "EditText"][1])
    for key in ("x", "ENTER", "y", "UP", "z", "DEL", "DEL"):
        app.cmd("key " + key)
    app.wait_text(re.compile(r"typed <b> <\n?y>|typed <b> <\\ny>"))
    app.wait_text("last nothing")
    app.cmd("key ESCAPE")
    app.wait_text("last exit")
    # A field that is also said to be focusable: the focus means the field.
    app.tap_text("to name")
    app.wait_text("name on, card off, both off")
    app.type("tim")
    app.wait_text("name <tim> inner <> second <>")
    app.tap_text("no focus")
    app.wait_text("name off, card off, both off")
    app.expect("no focused text input" in app.raw("type q"), "nothing has the focus")
    # A view with more in it than the field has it itself, and what is in it counts.
    app.tap_text("to card")
    app.wait_text("name off, card on, both off")
    for label, on in (("inner", "name off, card on, both off"), ("second", "name off, card off, both on")):
        app.tap_text(label)
        app.wait_text(on)
        app.type("in")
        app.tap_text("no focus")
        app.wait_text("name off, card off, both off")
        app.expect("no focused text input" in app.raw("type q"), f"{label} gave up the focus")
    app.wait_text("name <tim> inner <in> second <in>")


def scoped(app):
    page(app, "Scoped")
    app.wait_text("in second")
    app.tap_text("to first")
    app.wait_text("in first")
    app.tap_text("reset")
    app.wait_text("in second")


def unseen(app):
    page(app, "Unseen")
    for button, text in (("forward", "row 0"), ("forward", "row 2"), ("forward", "row 4"), ("forward", "apart"), ("forward", "nothing"),
                         ("backward", "row 4"), ("heading", "row 5")):
        app.tap_text(button)
        app.wait_text("found " + text)
    app.tap_text("tell")
    said(app, 'chart Sales Month 0.0...100.0 7 units ["May 10.0", "June 20.0"]')
    said(app, "content Age=5 Name=Tom!")
    app.wait_for("the slider that stands for the stars", lambda: [s for s in app.log if s.startswith("stands Stars")])
    app.tap_text("grow")
    app.settle()
    app.tap_text("tell")
    said(app, 'chart Sales Month 0.0...100.0 7 units ["May 30.0", "June 40.0"]')
    page(app, "Values")
    app.wait_text("values true true true true true")


def unused(app, key):
    """A shortcut that nothing takes goes to the text field that is in use, and there is none."""
    said = app.raw(f"key {key} meta")
    app.expect("no focused text input" in said, f"nothing takes {key}: {said}")


def middle(app, text):
    x1, y1, x2, y2 = app.wait_text(text).rect
    return (x1 + x2) // 2, (y1 + y2) // 2


def providers(app):
    page(app, "Providers")
    app.tap_text("waits")  # a view for editing takes the focus by a tap
    app.wait_text("focused")
    app.cmd("key c meta")
    app.settle()
    app.cmd("key v meta")
    app.wait_text("words first+first")
    app.cmd("key x meta")
    app.wait_text("words ")
    app.settle()
    app.cmd("key v meta")
    app.wait_text("words +first+first")
    for key, text in (("ESCAPE", "exit"), ("MOVE_HOME", "home"), ("MOVE_END", "end")):
        app.cmd("key " + key)
        app.wait_text("last " + text)
    (x, y), (to_x, to_y) = middle(app, "carry"), middle(app, "dropped nothing")
    app.cmd(f"touch down {x} {y}")
    time.sleep(1.2)
    for k in range(1, 9):
        app.cmd(f"touch move {x + (to_x - x) * k // 8} {y + (to_y - y) * k // 8}")
        time.sleep(0.05)
    app.cmd(f"touch up {to_x} {to_y}")
    app.wait_text("dropped carried")


def leaving(app):
    """What is used when it goes takes nothing with it, and leaves nothing behind that takes the touches."""
    page(app, "Leaving")
    # What is on the screen of each, and whether a finger is on it when it goes.
    kinds = {"menu": ("the menu", True), "picker": ("choice 1", True), "dates": ("the day", False), "field": ("over", False),
             "search": ("Cancel", False), "alert": ("an alert", False), "dialog": ("a dialog", False), "sheet": ("a sheet", False),
             "popover": ("a popover", False), "list": ("line 0", True), "hold": ("held", True)}
    for n, (kind, (shown, held)) in enumerate(kinds.items()):
        app.wait_text(f"rounds {n}")
        app.settle()
        x, y = middle(app, "with " + kind)
        app.cmd(f"tap {x} {y}")
        there = middle(app, shown)  # and no waiting for a still screen: a sheet is on its way in
        if held:
            app.cmd("touch down %d %d" % there)
        app.cmd("open checkuimore://leave")
        app.wait_text(f"rounds {n + 1}")
        if held:
            app.cmd(f"touch cancel {x} {y}")
        app.settle()
        for gone in (shown, "the menu", "one", "an alert", "a dialog", "a sheet", "a popover", "line 0", "held", "in it", "Cancel", "over"):
            app.no_text(gone)


def files(app):
    page(app, "Files")
    for ask, text in (("value", "value note.txt"), ("drawing", "drawing drawing.json"), ("both", "both 2")):
        app.tap_text("ask " + ask)
        app.tap_text("Save")
        app.wait_text("done " + text)
    app.tap_text("ask drawing")
    app.tap_text("Cancel")
    app.wait_text("done cancelled")
    app.tap_text("ask bring")
    app.tap_text("elsewhere")  # in the folder that the app opens it at
    app.wait_text("done brought offered")
    app.tap_text("ask bring")
    app.wait_text("elsewhere")
    app.tap_text("Files")      # back to where all is
    app.tap_text("drawing")
    app.wait_text("done brought [1,2]")
    app.tap_text("review")
    app.wait_text("done review")


def documents(app):
    """An app whose scene is a DocumentGroup: each kind is a launch of its own."""
    page(app, "Documents")
    app.tap_text("values")
    app.wait_text("documents values")
    app.settle()
    app.relaunch()
    app.tap_text("Create Document")
    app.wait_text("text <>")
    app.wait_text("file Untitled.txt editable")
    for button, text in (("add", "a"), ("add", "aa"), ("undo", "a"), ("redo", "aa"), ("add", "aaa")):
        app.tap_text(button)
        app.wait_text(f"text <{text}>")
        app.settle()
    was = int(re.search(r"\d+", app.find(re.compile("^jumps ")).text)[0])
    unused(app, "j")  # its commands are replaced by others
    app.cmd("key t meta")
    app.wait_text(f"jumps {was + 10}")
    app.shot("document")
    app.tap_text("Documents")
    app.tap_text("Untitled")
    app.wait_text("text <aaa>")
    app.tap_text("leave")
    app.wait_text("left")
    app.settle()
    app.relaunch()
    page(app, "Documents")
    app.tap_text("viewed")
    app.wait_text("documents viewed")
    app.settle()
    app.relaunch()
    app.no_text("Create Document")
    app.tap_text("Untitled")
    app.wait_text("file Untitled.txt read only")
    app.tap_text("add")
    unused(app, "j")  # its commands are removed
    unused(app, "t")
    app.settle()
    app.wait_text("text <aaa>")
    app.wait_text(f"jumps {was + 10}")
    app.tap_text("leave")
    app.wait_text("left")
    app.settle()
    app.relaunch()
    page(app, "Documents")
    app.tap_text("spoil")
    app.wait_text("documents references")
    app.settle()
    app.relaunch()
    app.tap_text("Broken")
    app.wait_text("The document “Broken.json” could not be opened.")
    app.tap_text("OK")
    app.tap_text("Create Document")
    app.wait_text("lines 0")
    app.tap_text("draw")
    app.tap_text("draw")
    app.wait_text("lines 2")
    app.settle()
    app.cmd("home")  # saves without closing
    app.cmd("resume")
    app.settle()
    app.relaunch()
    app.tap_text("Untitled")
    app.wait_text("lines 2")
    app.tap_text("draw later")
    app.wait_text("waits")
    app.tap_text("Documents")
    app.tap_text("Untitled")
    app.wait_text("lines 3")
    app.tap_text("leave")
    app.wait_text("left")
    app.settle()
    app.relaunch()
    drafts(app)


def drafts(app):
    """What a page writes only when it goes is in the file, and a save that fails is told, with the document still at hand."""
    page(app, "Documents")
    app.tap_text("drafts")
    app.wait_text("documents drafts")
    app.settle()
    app.relaunch()

    def back(name="Untitled"):
        app.tap_text("Documents")
        app.wait_text("Create Document")
        app.tap_text(name)

    app.tap_text("Create Document")
    app.wait_text("Untitled.csv <> 0")
    app.tap_text("where")
    start = "others are in "
    where = app.wait_for(start, lambda: [s for s in app.log if s.startswith(start)])[0][len(start):]
    for _ in range(2):
        app.tap_text("more")
    back()
    app.wait_text("Untitled.csv <dd> 0")
    # The app closes the page while the field has the focus, whose number is written only then.
    app.tap_text("more")
    count(app, 7)
    app.tap_text("done")
    app.tap_text("Untitled")
    app.wait_text("Untitled.csv <ddd> 7")
    # Another document takes its place.
    app.tap_text("Documents")
    app.tap_text("Create Document")
    app.wait_text("Untitled 2.csv <> 0")
    app.tap_text("more")
    count(app, 5)
    app.cmd(f"open {where}Untitled.csv")
    app.wait_text("Untitled.csv <ddd> 7")
    back("Untitled 2")
    app.wait_text("Untitled 2.csv <d> 5")
    # A save that fails for once.
    told = "The document “Untitled 2” could not be saved."
    app.tap_text("fail once")
    app.tap_text("more")
    app.tap_text("Documents")
    app.wait_text(told)
    app.shot("unsaved")
    app.tap_text("Try Again")
    app.no_text(told)
    app.tap_text("Untitled 2")
    app.wait_text("Untitled 2.csv <dd> 5")
    # One that goes on failing: again told, and back to the page with all that is in it.
    app.tap_text("fail always")
    app.tap_text("more")
    app.tap_text("Documents")
    app.wait_text(told)
    app.tap_text("Try Again")
    app.wait_text(told)
    app.tap_text("Keep Editing")
    app.wait_text("Untitled 2.csv <ddd> 5")
    app.tap_text("mend")
    back("Untitled 2")
    app.wait_text("Untitled 2.csv <ddd> 5")
    # While it is open: told once, and it stays open.
    app.tap_text("fail always")
    app.tap_text("more")
    app.tap_text("write")
    app.cmd("home")
    app.cmd("resume")
    app.wait_text(told)
    app.tap_text("OK")
    app.wait_text("Untitled 2.csv <dddd> 5")
    # The document that another one took the place of.
    app.cmd(f"open {where}Untitled.csv")
    app.wait_text(told)
    app.tap_text("Discard Changes")
    app.wait_text("Untitled.csv <ddd> 7")
    back("Untitled 2")
    app.wait_text("Untitled 2.csv <ddd> 5")
    app.tap_text("leave")
    app.wait_text("left")
    app.settle()
    app.relaunch()


def count(app, n):
    """Types it into the field for a number, which keeps the focus."""
    field = app.wait_for("the field", lambda: [m for m in app.nodes() if m.role == "EditText"])[0]
    app.tap_node(field)
    app.cmd("key DEL 3")
    app.type(str(n))


def split(app):
    app.relaunch("--device", "iPad")
    page(app, "Split")
    a, b, c, d = app.wait_text("the detail").rect
    wide, high = c - a, d - b
    app.expect(wide > 2 * high, f"the words are on one line: {wide} by {high}")
    app.tap_text("inspect")
    app.wait_text("inspected")
    app.settle()
    app.shot("split")
    detail = app.wait_text("the detail").rect
    app.expect(detail[2] - detail[0] >= wide and detail[3] - detail[1] <= high,
               f"three columns leave no room beside the inspector, but the content keeps its width: {detail}, needs {wide} by {high}")
    app.tap_text("fewer")
    app.settle()
    app.shot("split-two")
    detail, own = app.wait_text("the detail").rect, app.wait_text("inspected").rect
    app.expect(detail[2] <= own[0], f"side by side: {detail}, {own}")
    app.expect(detail[2] - detail[0] >= wide and detail[3] - detail[1] <= high, f"on one line: {detail}, needs {wide} by {high}")
