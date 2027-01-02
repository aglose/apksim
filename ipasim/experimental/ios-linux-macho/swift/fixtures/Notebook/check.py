"""Notebook: SwiftData: notes are added, ordered, counted by a predicate, changed, and there again after a new launch."""


def check(app):
    app.wait_text("0 notes, 0 pinned")
    for i, title in enumerate(("Pears", "Apples")):
        app.tap_text("Title")
        app.type(title)
        app.tap_text("Add Note")
        app.wait_text(f"{i + 1} notes, 0 pinned")
    app.expect(app.wait_text("Apples").rect[1] < app.wait_text("Pears").rect[1], "the notes are not in order")
    app.tap_text("Pears")
    app.wait_text("tag of Pears")
    app.tap_text("Pinned")
    app.cmd("back")
    app.settle()
    app.wait_text("2 notes, 1 pinned")
    app.shot("notes")
    app.relaunch()
    app.wait_text("2 notes, 1 pinned")
