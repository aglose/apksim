"""Classic: SwiftUI with ObservableObject and Combine: a list, a detail screen with bindings, a sheet, an alert, a grid, @AppStorage."""


def check(app):
    app.wait_text("Garden")
    app.wait_text("0 of 3 watered")
    app.shot("list")
    app.tap_text("Water All")
    app.wait_text("Water every plant?")
    app.wait_text("This takes 3.5 litres.")
    app.tap_text("Water")
    app.wait_text("3 of 3 watered")

    app.tap_text("Fern")  # a change in the detail screen shows in the list
    app.wait_text("Needs 1.0 litres")
    app.tap_text("Watered")
    app.tap_text("Balcony")
    app.shot("detail")
    app.cmd("back")
    app.settle()
    app.wait_text("2 of 3 watered")

    app.tap_text("Add Plant")
    app.wait_text("Give it a name")
    app.type("Mint")  # the field has the focus
    app.no_text("Give it a name")
    app.tap_text("Save")
    app.wait_text("Mint")
    app.wait_text("2 of 4 watered")

    app.tap_text("Places")
    app.wait_text("2 here")  # window and balcony
    app.wait_text("0 here")
    app.shot("places")

    app.tap_text("Options")
    app.wait_text("Litres are shown")
    app.tap_text("Show Litres")
    app.wait_text("Litres are hidden")
    app.relaunch()  # @AppStorage keeps it
    app.wait_text("0 of 3 watered")
    app.no_text("0.5 l")
