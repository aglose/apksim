"""Tetra, a text adventure: a C engine on CoreFoundation and stdio, drawn with CoreText in a view that is its own text input."""
import datetime
import re


def scale(app):
    return float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])


def rows(app):
    """The terminal's rows from the top, one accessibility element each, with single spaces."""
    nodes = sorted((n for n in app.nodes() if n.text or n.desc), key=lambda n: n.rect[1])
    return [(re.sub(r"\s+", " ", n.text or n.desc), n.rect) for n in nodes]


def says(app, text, seconds=10):
    """Waits for text, which may be broken over several rows."""
    app.wait_for(repr(text), lambda: text in " ".join(t for t, _ in rows(app)), seconds)


def enter(app, line, *expected):
    app.type(line)
    app.cmd("key ENTER")
    app.settle()
    for text in expected:
        says(app, text)


def prompt(app):
    return next((t for t, _ in reversed(rows(app)) if t.startswith(">")), None)


def check(app):
    s = scale(app)
    says(app, "Type help for what you can do. Old Quay Fog hangs over the water. A rope ladder leads down to a boat, and the warehouse")
    says(app, "You see a brass lantern, a rusty anvil.")
    app.shot("start")

    # Drawn with CoreText: the background, amber glyphs in the title's middle and none at its left, pale green text.
    row = next(r for t, r in rows(app) if t.startswith("You see"))
    app.expect(app.pixel(row[0] + 1, row[3] + 3 * s)[1] < 60, "a dark background")
    colours = app.region(*row)
    app.expect(any(c[1] > 200 and c[0] > 170 for c in colours), f"text in the row's frame: {sorted(colours.items(), key=lambda c: -c[1])[:4]}")
    amber = lambda c: c[0] > 200 and 150 < c[1] < 230 and c[2] < 130
    w = int(app.cmd("display").split("x")[0])
    middle = app.region(w * 0.3, 40 * s, w * 0.7, 110 * s)
    app.expect(any(amber(c) for c in middle), "the centred title")
    app.expect(not any(amber(c) for c in app.region(10, 40 * s, w * 0.2, 110 * s)), "nothing left of the title")

    # The whole game.
    game = [("take anvil", "The rusty anvil weighs 80.5 kg. No."), ("Take LANTERN", "Taken: brass lantern. It is half full of oil."),
            ("n", "It is pitch dark."), ("e", "The way east is locked."), ("s", "Old Quay"), ("down", "Rowing Boat"),
            ("take key", 'Taken: iron key. The tag says "office".'), ("take coin", "Taken: silver coin."), ("u", "Old Quay"),
            ("n", "It is pitch dark."), ("light", "The lantern is lit. Warehouse Crates up to the ceiling."),
            ("unlock", "Click. The way east is open."), ("e", "Harbour Master's Office"),
            ("take ledger", "You have what you came for. 120 points in 14 turns.")]
    for line, answer in game:
        enter(app, line, answer)
    app.shot("won")
    enter(app, "inventory", "leather ledger 2.40 kg brass lantern 1.25 kg iron key 0.05 kg silver coin 0.01 kg together 3.71 kg")
    clock = datetime.datetime(1923, 11, 5, 18, 30) + datetime.timedelta(minutes=7 * 16)
    enter(app, "score", f"120 points, 16 turns. It is {clock:%A %d %B %Y, %H:%M}.")
    enter(app, "add 1e1 0x10 .5", "3 numbers, 26.5 together")
    enter(app, "add 1 two", '"two" is not a number.')
    enter(app, "help", "add d down drop e east get go help i inventory l light look n north s score south take u unlock up w west")

    # The line editor: history, control and command keys, whole emoji.
    app.cmd("key DPAD_UP 2")
    app.settle()
    app.expect(prompt(app) == "> add 1 two", f"two up: {prompt(app)}")
    app.cmd("key DPAD_DOWN")
    app.settle()
    app.expect(prompt(app) == "> help", f"one down: {prompt(app)}")
    app.cmd("key U 1 ctrl")
    app.settle()
    app.expect(prompt(app) == ">", f"control-U: {prompt(app)}")
    app.type("take 👩‍🚀x")
    app.cmd("key DEL 2")
    app.type("moon")
    app.settle()
    app.expect(prompt(app) == "> take moon", f"deleting an emoji: {prompt(app)}")
    app.cmd("key ENTER")
    says(app, "There is no moon here.")
    app.cmd("key K 1 meta")
    app.settle()
    app.expect(len([t for t, r in rows(app) if "moon" in t]) == 0, "command-K clears")
    app.tap_text("look")  # on the bar above the keyboard
    says(app, "A desk, a chair, and forty years of paper.")

    # Without the keyboard there is more room.
    before = max(r[1] for t, r in rows(app) if t.startswith(">"))
    app.tap_text("Done")
    app.settle()
    after = max(r[1] for t, r in rows(app) if t == ">")
    app.expect(after > before + 100 * s, f"the prompt moves down: {before} {after}")
    app.shot("without-keyboard")
    app.tap(w / 2, after - 40 * s)
    app.settle()
    app.expect(max(r[1] for t, r in rows(app) if t == ">") < after - 100 * s, "a tap brings the keyboard back")

    # Many lines, one drawing.
    enter(app, "flood 500")
    says(app, "0500 tock")
    app.wait_text(re.compile(r"^500 lines, [12] drawings, 400 kept$"))

    # libc, CoreFoundation, threads, dispatch.
    enter(app, "selftest")
    app.wait_text(re.compile(r"^selftest: \d+ checks done$"), 60)
    failures = [line for line in app.log if "FAIL" in line]
    app.expect(not failures, "selftest:\n" + "\n".join(failures))

    # Written by the saver's thread; read again after a relaunch.
    enter(app, "drop coin", "Dropped.")
    app.wait_text(re.compile(r"^saved \d+×$"))
    app.relaunch()
    says(app, "Where were we? Harbour Master's Office A desk, a chair, and forty years of paper. You see a silver coin.")
    app.wait_text("restored")
    enter(app, "i", "together 3.70 kg")
