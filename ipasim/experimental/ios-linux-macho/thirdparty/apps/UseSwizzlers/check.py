"""Four libraries that swizzle UIKit and ask its objects for private things: IQKeyboardManager keeps fields above the keyboard,
DZNEmptyDataSet fills a table without rows, FDTemplateLayoutCell measures cells, FDFullscreenPopGesture goes back with a swipe from anywhere."""


def check(app):
    def top(text):
        return app.wait_text(text).rect[1]

    # IQKeyboardManager: a toolbar with the field's placeholder and arrows, and the screen moves up for a field below.
    app.tap_text("Order Form")
    at = top("Email")
    app.tap_text("Email")
    app.wait_text("Done")
    app.expect(top("City") == at - 176, "the keyboard does not reach this field: nothing moves")
    def notes():
        return [n for n in app.nodes() if "EditText" in n.line][-1].rect

    def grey():  # where the end of the placeholder is, right of what is typed
        l, t, r, b = notes()
        return sum(n for c, n in app.region(l + 200, t + 6, l + 400, b - 6).items() if 100 < c[0] < 200)

    app.tap_text("Next")
    app.wait_for("the screen above the keyboard", lambda: notes()[3] < 940)
    app.settle()
    app.expect(grey() > 100, "the placeholder of the library's text view")
    app.type("Ring twice")
    app.expect(grey() == 0, "it is gone: UIKit asks such a view for its delegate with each change")
    app.shot("above-keyboard")
    app.tap_text("Previous")
    app.wait_for("the screen back in place", lambda: top("City") == at - 176)
    app.type("a@b.c")
    app.tap_text("Previous")
    app.wait_text("kept a@b.c")
    app.tap_text("Done")
    app.no_text("Done")
    app.tap_text("Swizzlers")

    # DZNEmptyDataSet: seen while there are no rows, after reloadData and endUpdates, which it swizzles.
    app.tap_text("Empty Photos")
    app.wait_text("Please Allow Photo Access")
    l, t, r, b = app.wait_for("the image", lambda: next((n for n in app.nodes() if n.id == "empty set background image"), None)).rect
    app.expect(app.pixel((l + r) // 2, (t + b) // 2)[2] == 0, "tinted")
    app.shot("empty")
    app.tap(393, 1050)
    app.wait_for("the tap on the view", lambda: any("tapped the empty view" in s for s in app.log))
    app.cmd("tap-text Continue")
    app.wait_text("Loading")
    app.wait_text("Harbour")
    app.no_text("Continue")
    app.wait_for("the delegate", lambda: any("empty view gone, scrolls: 1" in s for s in app.log))
    for name in ("Beach", "Harbour"):
        y = (top(name) + app.find(name).rect[3]) // 2
        app.cmd(f"swipe 700 {y} 100 {y} 300")
        app.no_text(name)
        app.settle()
    app.wait_text("Please Allow Photo Access")
    app.tap_text("Swizzlers")

    # FDTemplateLayoutCell: each row is as high as its text, by the library's cache.
    app.tap_text("Long Feed")
    heights = [top(f"Post {n - 1}") - top(f"Post {n}") for n in (30, 29, 28, 27)]
    app.expect(all(b > a + 20 for a, b in zip(heights, heights[1:])), f"longer posts are higher: {heights}")
    app.tap_text("Post 29")
    app.wait_text(f"{heights[1] / 2:.1f}, cached 1")
    app.settle()
    app.tap_text("Add")
    app.wait_text("Post 31")
    app.settle()
    app.expect(top("Post 28") - top("Post 29") == heights[1], "the cache has made room for the new row")
    app.expect(top("Post 30") - top("Post 31") < heights[0], "one short line")
    app.shot("feed")
    app.cmd("rotate landscape")
    app.settle()
    wide = top("Post 28") - top("Post 29")
    app.expect(wide < heights[1], f"its cache has heights of their own for a screen on its side: {wide}")
    app.shot("feed-wide")
    app.cmd("rotate portrait")
    app.settle()
    app.expect(top("Post 28") - top("Post 29") == heights[1], "and the first ones again")
    app.tap_text("Swizzlers")

    # FDFullscreenPopGesture: the pan takes the target and the action of UIKit's own recognizer.
    app.tap_text("Cover")
    app.wait_text("Swipe from anywhere")
    app.expect(app.find("Cover") is None and app.wait_text("Swizzlers").rect[3] <= 0, "without a bar")
    app.cmd("swipe 300 900 360 905 200")
    app.settle()
    app.wait_text("Swipe from anywhere")  # too short, and it falls back
    app.tap(90, 550)
    app.cmd("swipe 300 900 700 910 200")
    app.settle()
    app.wait_text("Swipe from anywhere")
    app.tap(90, 550)
    app.cmd("swipe 300 900 700 910 200")
    app.wait_text("Order Form")
    app.settle()
    app.expect(app.wait_text("Swizzlers").rect[1] > 0, "with its bar again")
    app.shot("back")
    app.cmd("appearance dark")
    app.tap_text("Order Form")
    app.tap_text("Email")
    app.wait_text("Done")
    app.settle()
    app.shot("dark")
