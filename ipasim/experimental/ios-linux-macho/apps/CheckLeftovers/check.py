"""Classes that few apps use and the other checks leave out: each page is opened by its name."""
import os
import re

from apptest import OUT

NAMED = "video" in os.environ.get("APKSIM_IOS_PLUGINS", "")
THERE = NAMED or (OUT / "plugins" / "video" / "apksim-plugin.properties").exists()
ARGS = ("--plugin", "video") if THERE and not NAMED else ()
SKIPPED = "" if THERE else 'trimming a film (the plugin "video" is not there: plugins/video/build.py)'
GAPS = {
    "CIRAWFilter: a raw file of this sort (DNG without compression or with lossless JPEG is read)",
    "Core Data: only SQLite file and in-memory stores are supported",  # a type that nobody registered
    "Core Data: migrating a store of the app's own",
    "CoreMotion: batches of values, which only a watch gives",
    "CoreMotion: movement disorders, which only a watch records",
    "CoreMotion: depths under water, which only a watch measures",
    "Vision: VNDetectHumanBodyPose3DRequest",
    "Vision: VNCoreMLModel (there is no Core ML)",
}


def said(app, start, text):
    return [s for s in app.log[start:] if text in s]


def page(app, name):
    was = len(app.log)
    app.cmd("open checkleft://" + name)
    app.wait_for(f"the end of {name}", lambda: said(app, was, "done " + name))
    app.settle()
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    return was


def slider(app, name):
    return next((n for n in app.nodes() if n.desc.split(" (")[0] == name), None)


def slide(app, name, to):
    """From where the thumb is to a part of the slider's length."""
    n = app.wait_for(name, lambda: slider(app, name))
    x1, y1, x2, y2 = n.rect
    at = int(re.search(r"\((\d+)%\)", n.desc)[1]) / 100
    app.cmd(f"drag {x1 + 28 + (x2 - x1 - 56) * at:.0f} {(y1 + y2) // 2} {x1 + (x2 - x1) * to:.0f} {(y1 + y2) // 2} 300")
    app.settle()


def film(app):
    page(app, "Film")
    app.wait_text("film there")
    app.tap_text("Trim")
    app.wait_text(re.compile("0.0 . 2.0 s of 3.0"))
    slide(app, "Start", 0.98)  # the end moves with it, and the piece keeps at least a tenth of a second
    app.wait_text(re.compile("2.9 . 3.0 s of 3.0"))
    slide(app, "Start", 0.0)
    app.wait_text(re.compile("0.0 . 2.0 s of 3.0"))
    app.keep("trim")
    app.tap_text("Save")
    app.wait_text("saved 2.0 s")
    app.tap_text("Trim")
    app.wait_text(re.compile("0.0 . 2.0 s of 3.0"))
    app.tap_text("Cancel")
    app.wait_text("cancelled")


def check(app):
    app.wait_text("page none")
    page(app, "Stores")
    app.expect("Core Data: migrating a store of the app's own" in app.gaps(), "a migration that is missing is said")
    page(app, "Pictures")
    app.keep("pictures")

    # An author is found again with the item; a canvas gets the palette of the page's state.
    page(app, "People")
    app.expect(not app.find("Pen"), "no palette yet")
    app.tap_text("Draw")
    app.wait_text("Pen")
    app.tap_text("Extra")
    app.wait_text("extra tapped")
    app.tap_text("Pen")
    app.wait_text("Width")
    app.keep("palette")
    slide(app, "Width", 1.0)
    app.tap_text("Tell")
    app.wait_text(re.compile("pen widest$"))
    app.tap_text("Pen")
    app.no_text("Width")
    app.tap_text("Hide")
    app.no_text("Extra")

    page(app, "Regions")
    app.cmd("voiceover on")
    app.cmd("voiceover drag right half > far end")
    app.wait_text("right dropped at 280")
    app.cmd("voiceover drag left half > far end")
    app.wait_text("left dropped at 280")
    app.expect(app.raw("voiceover drag box > far end").startswith("not found"), "a view with places of its own is none itself")
    app.cmd("voiceover off")

    page(app, "Search")
    app.wait_text("pear")
    app.expect(app.find("below the search"), "the page stays around the search")
    app.keep("search")

    page(app, "Glyph")
    r, g, b = app.pixel(2 * 35, 2 * 122)[:3]
    app.expect(r > 200 and g < 60, ("the picture stands before the letters", r, g, b))
    r, g, b = app.pixel(2 * 35, 2 * 250)[:3]
    app.expect(r > 200 and g < 60, ("and in a label", r, g, b))

    if THERE:
        film(app)

    page(app, "Paper")
    was = len(app.log)
    app.cmd("screenshot")
    app.wait_text("screenshot taken")
    app.wait_for("the PDF", lambda: said(app, was, "bytes of PDF, page 1, {{0, 0}, {200, 300}}"))

    page(app, "Motion")
    app.cmd("permission grant motion")
    app.cmd("motion headphones on")
    app.cmd("motion activity walking")
    app.cmd("motion steps 5")
    was = page(app, "Motion")
    app.wait_text("linked")
    app.wait_text("walking")
    app.wait_for("the status", lambda: said(app, was, "headphones connected"))
    app.wait_for("a few values", lambda: said(app, was, "what was stopped at once"))
    app.expect(not said(app, was, "FAIL"), "\n".join(app.log[was:]))
    app.cmd("motion tilt 30 0 0")
    app.wait_text(re.compile("^roll 30"))
    app.cmd("motion headphones off")
    app.wait_text("link lost")
    app.wait_for("the status", lambda: said(app, was, "headphones disconnected"))

    page(app, "Sight")
