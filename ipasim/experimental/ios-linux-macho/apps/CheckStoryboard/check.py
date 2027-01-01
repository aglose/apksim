"""A storyboard app: launch from UIMainStoryboardFile, prototype and fixed cells, segues of every kind, unwinding,
embedding, outlets, actions, gestures, runtime attributes, size classes, plain nibs, and texts translated by .strings
files."""

import re
import time

ARGS = ["--locale", "en_US"]


def check(app):
    app.wait_text("Lisbon")
    app.wait_text("4 days")  # and not "(asleep)": the cell's outlets were connected when it woke
    app.expect(any("tab items: ok" in s for s in app.log), "the tab items of a nib")
    app.shot("trips")

    # A cell's segue, with an embedded controller, and one that is refused.
    app.tap_text("Oslo")
    app.wait_text("Map of Oslo")
    app.wait_text("Pack light")
    app.no_text("Lisbon")
    app.shot("trip")
    title, box = app.find("Oslo").rect, app.find("Map of Oslo").rect
    app.expect(box[1] > title[1], f"the embedded map is below the title: {title} {box}")
    scale = float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])
    app.expect(title[0] == 20 * scale, f"the title is 20 points inside the safe area: {title}")
    hint = app.find("Pack light").rect
    app.expect(hint[0] == 16 * scale, f"the hint is at the margin of a controller's view, 16 points: {hint}")
    app.tap_text("Forbidden")
    app.wait_text("No, thanks")
    app.tap_text("Card")
    app.wait_text("Card of Oslo")
    app.tap_text("Close")
    app.no_text("Card of Oslo")
    app.tap_text("Book")
    app.wait_text("Booked with Book")
    app.shot("card")
    app.tap_text("Close")
    app.no_text("Booked with Book")
    app.cmd("back")
    app.wait_text("Lisbon")

    # A bar button's segue to a sheet, and unwinding from it.
    add = app.wait_for(
        "the add button", lambda: next((n for n in app.nodes() if n.desc == "Add" or n.text == "Add"), None)
    )
    app.tap_node(add)
    app.wait_text("Save")
    app.type("Rome")
    app.shot("add")
    app.tap_text("Save")
    app.wait_text("Rome")
    app.wait_text("1 days")
    app.no_text("Save")
    app.tap_node(add)
    app.tap_text("Cancel")
    app.wait_text("Nothing added")

    # Outlets, collections, runtime attributes, variations by size class.
    app.tap_text("Controls")
    app.wait_text("stars 1 2 3, corner 12, high 60")
    app.shot("controls")
    rank = app.wait_text("Rank")
    app.expect(rank.id == "rank", f"the identifier of the badge: {rank}")
    size = ((rank.rect[2] - rank.rect[0]) / scale, (rank.rect[3] - rank.rect[1]) / scale)
    app.expect(size == (120, 60), f"the badge's size: {size}")
    app.cmd("rotate left")
    app.settle()
    turned = app.wait_text("Rank").rect
    app.shot("controls-turned")
    app.expect(turned[3] - turned[1] == 40 * scale, f"the badge in a landscape window, compact both ways: {turned}")
    app.cmd("rotate portrait")
    app.settle()
    app.expect(app.wait_text("Rank").rect == rank.rect, f"the badge after turning back: {app.find('Rank').rect}")
    toggle = next(n for n in app.nodes() if "witch" in n.role)
    app.tap_node(toggle)
    app.wait_text("switch off")
    app.tap_text("Month")
    app.wait_text("segment 2")
    x, y = (rank.rect[0] + rank.rect[2]) // 2, (rank.rect[1] + rank.rect[3]) // 2
    app.cmd(f"tap {x} {y}")
    app.cmd(f"tap {x} {y}")
    app.settle()
    app.wait_text("2 taps")

    # A collection view from the storyboard: its layout, a cell, a header, the segue of a cell; a text view and a
    # picker.
    app.tap_text("Photos")
    app.wait_text("This week")
    app.wait_text("Older")
    app.shot("photos")
    a, b, d = (next(n for n in app.nodes() if n.text == t).rect for t in "ABD")
    step = ((b[0] - a[0]) / scale, (d[1] - a[1]) / scale)
    app.expect(a[0] == 16 * scale and step == (130.5, 112), f"the flow layout of the storyboard: {a} {b} {d}")
    # What the controller tied to its view stands still, as the collection is a view in that one.
    count = app.wait_text("7 photos").rect
    w, h = (int(v) for v in app.cmd("display").split()[0].split("x"))
    app.expect(count[2] == w - 20 * scale and count[3] == h - 200 * scale, f"a label tied to the controller's view: {count}")
    app.cmd("swipe 300 1100 300 900 400")
    app.settle()
    moved = next(n for n in app.nodes() if n.text == "A").rect
    app.expect(moved[1] < a[1] - 60 and app.wait_text("7 photos").rect == count, f"scrolled from {a} to {moved}, the label is at {count}")
    app.cmd("swipe 300 900 300 1300 400")
    app.settle()
    app.tap_text("B")
    app.wait_text("Photo B")
    app.wait_text("Written in the storyboard, fixed, capitals 2")
    app.shot("note")
    # The page is asked before its back button goes back, and says no the first time.
    def back():
        return min((n for n in app.nodes() if n.text == "Photos" or n.desc == "Photos"), key=lambda n: n.rect[1])
    app.tap_node(back())
    app.wait_text("Asked first")
    app.wait_text("Written in the storyboard, fixed, capitals 2")
    app.tap_node(back())
    app.wait_text("This week")

    # A table whose rows are in the storyboard, a view from a nib, a controller from its own nib.
    app.tap_text("Settings")
    app.wait_text("1 object, the banner")
    app.wait_text("Version 1.0")
    app.shot("settings")
    app.tap_text("Units")
    app.wait_text("row 1")
    app.tap_text("Licences")
    app.wait_text("From its own nib: HelpView")
    x, y = next(n for n in app.nodes() if n.desc == "Close").rect[:2]
    app.expect(app.pixel(x + 7 * scale, y + 15 * scale)[:3] != (255, 255, 255), "a close button of a nib shows nothing")
    x, y = x - 300 * scale, y + 110 * scale
    app.expect(app.pixel(x + 22 * scale, y + 22 * scale)[:3] != (255, 255, 255), "the picture behind a button of a nib")
    app.shot("help")
    app.tap_text("Done")
    app.no_text("From its own nib: HelpView")
    app.expect(any("the kit says Done, Cancel" in s for s in app.log), "the kit's words")

    app.quit()
    app.args = ["--locale", "de_DE"]
    app.launch()
    app.expect(any("the kit says Fertig, Abbrechen" in s for s in app.log), "the kit's words in German")
    app.tap_text("Lisbon")
    app.wait_text("Leicht packen")

    # A main thread that is busy: each command says so in time, and where, and the app goes on after it.
    app.quit()
    app.args, app.env["APKSIM_COMMAND_SECONDS"], app.env["CHECK_STORYBOARD_HANG"] = ARGS, "6", "1"
    app.launch()
    app.tap_text("Photos")
    app.wait_text("7 photos")
    for command, most in ("tap-text 7 photos", 6), ("settle 1000", 6), ("nodes", 6), ("tap-text 7 photos", 6):
        start = time.time()
        said, took = app.raw(command), time.time() - start
        app.expect(said.startswith("error: ") and "the main thread did not answer for" in said, f"`{command}` answered: {said}")
        app.expect(took < most + 5, f"`{command}` answered after {took:.0f} s")
    app.expect(any("the main thread is busy at" in s for s in app.log), "the log does not say where it is busy")
    app.wait_for("an answer again", lambda: not app.raw("stats").startswith("error"), 40)
    # What was answered with an error does not happen later: the second tap would make it sleep again.
    for i in range(3):
        time.sleep(1)
        app.expect(not app.raw("stats").startswith("error"), "a command that was given up ran later")
    app.wait_text("7 photos")
