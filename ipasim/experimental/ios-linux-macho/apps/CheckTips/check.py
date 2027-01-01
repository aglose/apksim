"""Trails: TipKit's inline and popover tips, their rules, options, groups and styles, what is kept over a launch, and UIKit's side."""
GAPS = set()


def check(app):
    app.wait_text("Save as a favorite")
    app.wait_text("Filter is pending")
    app.shot("inline")
    app.tap_text("Learn more")
    app.wait_text("Did learn 0")
    app.tap_text("Open settings")
    app.wait_text("Did settings 1 settings")
    app.tap_text("Close")
    app.no_text("Save as a favorite")

    # Three openings in a week and signed in.
    app.tap_text("Sign in")
    for _ in range(3):
        app.wait_text("Filter is pending")
        app.tap_text("Open a trail")
    app.wait_text("Filter the trails")
    app.wait_text("Show only those that are open.")
    app.settle()
    app.shot("popover")
    app.tap_text("Close")
    app.no_text("Filter the trails")
    app.wait_text("Filter is over: tipClosed")

    # Kept.
    app.relaunch()
    app.wait_text("Filter is over: tipClosed")
    app.no_text("Save as a favorite")

    # Shown twice and never again; another content is another tip.
    app.tap_text("News")
    app.wait_text("News 1")
    app.shot("news")
    app.tap_text("Next")
    app.wait_text("News 2")
    app.relaunch()
    app.tap_text("News")
    app.wait_text("News 1")
    app.relaunch()
    app.tap_text("News")
    app.wait_text("Number 1")
    app.no_text("News 1")

    app.tap_text("Pair")
    app.wait_text("First of two")
    app.no_text("Second of two")
    app.tap_text("Close")
    app.wait_text("Second of two")
    app.wait_text("in a style of ours")
    app.no_text("First of two")
    app.shot("pair")
    app.tap_text("Enough")
    app.wait_text("No more")

    app.tap_text("Old")
    app.wait_text("Hold to sort")
    app.wait_text("Tap here for more")
    app.settle()
    app.shot("uikit")
    app.tap_text("Close")
    app.wait_text("More")
    app.shot("uikit-closed")
    app.expect(app.gaps() == GAPS, app.gaps() ^ GAPS)
