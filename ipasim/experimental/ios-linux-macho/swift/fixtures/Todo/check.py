"""Todo: @Observable, NavigationStack, forms and their controls, a sheet with an error alert, search, deleting by a swipe."""

ARGS = ["--locale", "en_US", "--timezone", "UTC"]


def check(app):
    app.wait_text("Tasks")
    app.wait_text("Buy milk")
    app.wait_text("15 min, High")
    app.wait_text("75 minutes left")
    app.shot("list")
    app.tap_text("Finish Buy milk")
    app.wait_text("60 minutes left")
    app.tap_text("Done")  # the filter
    app.no_text("Call Bo")
    app.tap_text("Reopen Buy milk")
    app.wait_text("Nothing Here")
    app.tap_text("All")

    app.tap_text("Call Bo")
    app.wait_text("15 minutes")
    app.tap_text("Increment")
    app.wait_text("20 minutes")
    app.tap_text("Due Date")
    app.wait_text("Due")
    app.shot("editor")
    app.cmd("back")
    app.settle()
    app.wait_text("20 min, High")

    app.tap_text("Add Task")
    app.type("buy MILK")
    app.tap_text("Create")
    app.wait_text("\u201cbuy MILK\u201d is on the list already.")
    app.tap_text("OK")
    for _ in "buy MILK":
        app.cmd("key DEL")
    app.type("Water plants")
    app.tap_text("Create")
    app.wait_text("Number")  # its editor opens
    app.cmd("back")
    app.settle()
    app.wait_text("95 minutes left")

    row = app.wait_text("Pack bags")
    y = (row.rect[1] + row.rect[3]) // 2
    app.cmd(f"drag 700 {y} 300 {y} 300")
    app.settle()
    app.tap_text("Delete")
    app.no_text("Pack bags")
    app.tap_text("Stats")
    app.wait_text("0 of 3 done")
    app.wait_text("Buy milk, Call Bo, and Water plants")
    app.shot("stats")
    app.tap_text("Back to the Tasks")
    app.wait_text("50 minutes left")
