"""Counter: @State changes what is on the screen; a view comes and goes with a condition; a disabled button."""


def check(app):
    app.wait_text("Count: 0")
    app.tap_text("Reset")  # disabled: nothing happens
    app.tap_text("More")
    app.tap_text("More")
    app.wait_text("Count: 2")
    app.tap_text("Less")
    app.wait_text("Count: 1")
    app.no_text("That is a lot")
    app.tap_text("Increment")  # the stepper's plus
    app.wait_text("Step 2")
    for _ in range(5):
        app.tap_text("More")
    app.wait_text("Count: 11")
    app.wait_text("That is a lot")
    app.shot("eleven")
    app.tap_text("Reset")
    app.wait_text("Count: 0")
    app.no_text("That is a lot")
