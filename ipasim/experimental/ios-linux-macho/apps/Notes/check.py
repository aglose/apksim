"""Notes: UISceneDelegate, table editing (swipe, undo, reorder), UITextView, keyed archives, share sheet."""
import plistlib
import re

ARGS = ["--locale", "en_US", "--timezone", "America/New_York"]
TODAY = True
SAMPLES = ["Groceries", "Café ideas", "Call the plumber", "Zürich trip", "Books to read"]
SCALE = 2
# On iOS other apps and services are in the sheet too; Notes needs its Copy only, which works.
GAPS = {"UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to"}


def width(app):
    return int(app.cmd("display").split("x")[0])


def middle(node):
    return (node.rect[1] + node.rect[3]) // 2


def order(app, wanted):
    """The wanted texts that are on screen, from top to bottom."""
    seen = sorted((n.rect[1], n.text) for n in app.nodes() if n.text in wanted)
    return [t for _, t in seen]


def slide(app, text, dx):
    """Drags a row sideways far enough to uncover its buttons, not far enough to trigger one."""
    y, x = middle(app.wait_text(text)), width(app) // 2
    app.cmd(f"drag {x - dx // 2} {y} {x + dx // 2} {y} 300")
    app.settle()


def reorder(app, text, y):
    app.cmd(f"drag {width(app) - 22 * SCALE} {middle(app.wait_text(text))} {width(app) - 22 * SCALE} {int(y)} 700")
    app.settle()


def library(app):
    """The archive as a property list, and the texts in it."""
    found = list(app.data.rglob("notes.archive"))
    if not found:
        return None, []
    plist = plistlib.loads(found[0].read_bytes())
    return plist, [o for o in plist["$objects"] if isinstance(o, str)]


def edit_and_delete(app):
    app.wait_text("No Notes")
    app.shot("1-empty")
    app.tap_text("Compose")
    app.wait_text("0 words, 0 characters")
    app.type("Shopping")
    app.cmd("key ENTER")
    app.type("Eggs, flour")
    app.wait_text("3 words, 20 characters")
    app.shot("2-editor")

    # Autosave: the file has the text while the editor is still open, in Apple's archive format.
    app.wait_for("the autosave", lambda: "Shopping\nEggs, flour" in library(app)[1])
    plist, _ = library(app)
    app.expect(plist["$archiver"] == "NSKeyedArchiver" and plist["$version"] == 100000, "not a keyed archive")
    app.expect(set(plist["$top"]) == {"notes", "version"} and plist["$top"]["version"] == 2, f"$top is {plist['$top']}")
    app.expect(plist["$objects"][0] == "$null", "an archive's first object is $null")

    app.tap_text("Done")
    app.no_text("Done")
    app.tap_text("Notes")  # the back button
    app.wait_text("Shopping")
    for text in ("Eggs, flour", "Today"):
        app.wait_text(text)

    # A note without text is not kept.
    app.tap_text("Compose")
    app.wait_text("0 words, 0 characters")
    app.cmd("back")
    app.settle()
    app.wait_text("Shopping")
    app.expect(not app.find("New Note"), "a blank note stayed in the list")

    app.relaunch()
    app.tap_text("Shopping")
    app.wait_text("3 words, 20 characters")

    # Deleting from the editor, and taking it back.
    app.tap_text("Delete")
    app.shot("3-delete-sheet")
    app.tap_text("Delete Note")
    app.wait_text("“Shopping” deleted")
    app.wait_text("No Notes")
    app.shot("4-undo-bar")
    app.tap_text("Undo")
    app.wait_text("Eggs, flour")
    app.wait_text("Today")
    app.no_text("No Notes")

    slide(app, "Shopping", -200)
    app.shot("5-swiped")
    app.tap_text("Delete")
    app.wait_text("No Notes")
    app.no_text("“Shopping” deleted", 15)  # the bar goes away by itself
    app.relaunch()
    app.wait_text("No Notes")


def list_and_search(app):
    app.tap_text("Add Sample Notes")
    app.wait_text("Groceries")
    app.no_text("Add Sample Notes")
    app.shot("6-samples")
    app.expect(order(app, SAMPLES) == SAMPLES, f"sections by date, but the order is {order(app, SAMPLES)}")
    heads = ["Today", "Previous 7 Days", "Previous 30 Days", "Older"]
    app.expect(order(app, heads) == heads, f"section headers {order(app, heads)}")
    # Once as the section's header, once as the row's relative date.
    app.expect(order(app, ["Yesterday"]) == ["Yesterday"] * 2, "yesterday's header and date")
    app.wait_text("Milk Coffee beans Two lemons")
    app.wait_text("Train at 8:14, platform 5")

    app.tap_text("Search Notes")
    app.type("cafe")  # no accent: the search ignores case and diacritics
    app.no_text("Groceries")
    app.wait_text("Café ideas")
    app.shot("7-search")
    app.type("x")
    app.wait_text("No Results for “cafex”")
    app.expect(not app.find("Add Sample Notes"), "samples are offered for an empty search")
    app.tap_text("Cancel")
    app.wait_text("Groceries")
    app.expect(order(app, SAMPLES) == SAMPLES, "all notes after Cancel")


def pin_and_reorder(app):
    pinned = ["Zürich trip", "Books to read", "Groceries"]
    top = app.wait_text("Today").rect[1]
    for name in pinned:
        slide(app, name, 200)
        app.tap_text("Pin")
        app.no_text("Pin")
    app.settle()
    app.expect(app.wait_text("Pinned").rect[1] == top, "the new first section is not at the top of the list")
    app.no_text("Previous 7 Days")  # its only note moved
    app.expect(order(app, SAMPLES) == pinned + ["Café ideas", "Call the plumber"], f"pinned first: {order(app, SAMPLES)}")

    app.tap_text("Edit")
    app.wait_text("Done")
    app.shot("8-editing")
    reorder(app, "Groceries", middle(app.wait_text("Zürich trip")) - 30)
    app.expect(order(app, pinned) == ["Groceries", "Zürich trip", "Books to read"], f"moved to the top: {order(app, pinned)}")
    # Dropped among the unpinned notes, it stays the last pinned one.
    reorder(app, "Groceries", middle(app.wait_text("Call the plumber")))
    app.expect(order(app, SAMPLES)[:3] == pinned, f"clamped to its section: {order(app, SAMPLES)}")
    reorder(app, "Books to read", middle(app.wait_text("Zürich trip")) - 30)
    app.tap_text("Done")
    now = ["Books to read", "Zürich trip", "Groceries", "Café ideas", "Call the plumber"]
    app.expect(order(app, SAMPLES) == now, f"after editing: {order(app, SAMPLES)}")
    app.wait_for("the save", lambda: library(app)[1])
    app.settle()
    app.relaunch()
    app.wait_text("Pinned")
    app.expect(order(app, SAMPLES) == now, f"after a relaunch: {order(app, SAMPLES)}")

    app.tap_text("Sort")
    app.wait_text("Date Edited")
    app.shot("9-sort-menu")
    app.tap_text("Title")
    app.wait_text("By Title")
    app.expect(order(app, SAMPLES) == now, f"by title: {order(app, SAMPLES)}")  # Café before Call
    app.expect(not app.find("Older"), "ages are not shown when sorted by title")


def share_and_lifecycle(app):
    app.tap_text("Groceries")
    app.wait_text("6 words, 38 characters")
    app.tap_text("Share")
    app.wait_text("Copy")
    app.shot("10-share")
    app.tap_text("Copy")
    app.no_text("Copy")
    clip = app.cmd("clipboard")
    app.expect(clip.startswith("Groceries") and clip.endswith("Two lemons"), f"the clipboard has {clip!r}")

    # The end of the text, then Home: the scene resigns active and the edit is saved at once.
    app.tap_node(app.wait_text(re.compile("Two lemons")))
    app.cmd("type  Salt")
    app.cmd("home")
    app.wait_for("the save on Home", lambda: any("Salt" in t for t in library(app)[1]))
    app.cmd("resume")
    app.settle()
    app.cmd("back")
    app.settle()

    app.cmd("appearance dark")
    app.settle()
    app.shot("11-dark")
    app.expect(app.pixel(6, app.pixels()[1] - 90) == (0, 0, 0), "the dark system background is black")
    app.cmd("rotate landscape")
    app.settle()
    app.wait_text("Books to read")
    app.shot("12-landscape")
    app.cmd("rotate portrait")
    app.cmd("appearance light")
    app.settle()


def damaged_file(app):
    app.quit()
    path = next(app.data.rglob("notes.archive"))
    path.write_bytes(b"bplist00 this is not an archive")
    app.launch()
    app.wait_text("No Notes")
    app.expect(path.with_name("notes.archive.damaged").exists(), "the damaged library was not set aside")


def check(app):
    edit_and_delete(app)
    list_and_search(app)
    pin_and_reorder(app)
    share_and_lifecycle(app)
    damaged_file(app)
