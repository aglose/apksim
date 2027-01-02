"""Dealboard: an app on home-made versions of the runtime-heavy libraries (swizzling, proxies, KVO, dependency injection).

Its Diagnostics screen runs a small XCTest over them; the rest checks the same machinery through the user interface."""
import pathlib
import re


def scale(app):
    return float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])


def part(app, text, seconds=10):
    return app.wait_text(re.compile(re.escape(text)), seconds)


def edit_field(app, label, text):
    """Replaces the text of the form's field in the row called `label`: taps behind its last character and deletes."""
    s = scale(app)
    w = int(app.cmd("display").split("x")[0])
    row = app.wait_text(label).rect
    app.tap(w - 44 * s, (row[1] + row[3]) / 2)
    app.cmd("key DEL 40")
    app.settle()
    app.type(text)


def check(app):
    s = scale(app)
    w = int(app.cmd("display").split("x")[0])
    # Seeds mapped from JSON; the header follows the board's weighted total with key-value observing.
    app.wait_text("Weighted: €50,600")
    part(app, "Harbour crane refit – Ines Roth")
    part(app, "€42000 at 50 % · hot")
    part(app, "€18500 at 80 %")
    order = [part(app, t).rect[1] for t in ("Ferry timetable app", "Harbour crane", "School solar roof", "Bakery ovens ×4")]
    app.expect(order == sorted(order), f"sections by stage: {order}")
    app.shot("board")

    # A form made from the model's properties; a refused value, then a percentage that validation turns into a fraction.
    app.tap_node(part(app, "Harbour crane refit"))
    for label in ("Title", "Amount", "Probability", "Stage", "Hot"):
        app.wait_text(label)
    app.no_text("Weighted")  # computed: not in the form
    app.shot("form")
    edit_field(app, "Probability", "200")
    app.tap_text("Done")
    app.wait_text("The probability must lie between 0 and 100 %.")
    app.tap_text("OK")
    edit_field(app, "Probability", "75")
    row = app.wait_text("Stage").rect
    app.tap(w - 56 * s, (row[1] + row[3]) / 2)  # the stepper's plus
    app.wait_text("Negotiation")
    app.tap_text("Done")
    app.wait_text("Weighted: €61,100")
    part(app, "€42000 at 75 % · hot")
    app.expect(part(app, "Harbour crane").rect[1] < part(app, "School solar roof").rect[1], "same stage: by amount")

    # Plug-ins by +load and by name.
    app.tap_text("Export")
    app.wait_text("Export as")
    order = [app.wait_text(t).rect[1] for t in ("Summary", "CSV", "Markdown")]
    app.expect(order == sorted(order), f"plug-ins by priority: {order}")
    app.tap_text("Summary")
    part(app, "4 deals, average 20625.00, largest 42000")
    app.tap_text("Close")
    app.tap_text("Export")
    app.tap_text("Markdown")
    app.wait_text("- Ada Okafor")
    app.shot("markdown")
    app.tap_text("Close")

    # A new deal, through the mutable proxy of a to-many property.
    app.tap_text("Add")
    edit_field(app, "Amount", "1000")
    edit_field(app, "Title", "  Lighthouse lamp ")
    app.tap_text("Done")
    app.wait_text("Weighted: €61,200")
    part(app, "Lighthouse lamp – nobody")

    # The library checks.
    tests = sum(len(re.findall(r"^- \(void\)test", f.read_text(), re.M)) for f in pathlib.Path(__file__).parent.glob("Diagnostics/*Tests.m"))
    app.tap_text("Diagnostics")
    app.wait_text(re.compile(r"checks (passed|failed)"), 60)
    app.shot("diagnostics")
    if not app.find(f"All {tests} checks passed"):
        app.expect(False, "diagnostics:\n" + "\n".join(line for line in app.log if "FAIL" in line))
    app.wait_text("Launches: 1")
    app.wait_text("Last deal: New deal")
    app.wait_text("Screens: Deals > Form > Deals > Form > Deals")

    # Archived with secure coding.
    app.relaunch()
    app.wait_text("Weighted: €61,200")
    part(app, "Lighthouse lamp – nobody")
    app.tap_text("Diagnostics")
    app.wait_text("Launches: 2")
    app.wait_text("Screens: Deals")
