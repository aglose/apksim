"""The reader of the screen: its order, its cursor and what it does, and apps that follow the cursor or move it."""
import json

SECONDS = 90


def check(app):
    app.wait_text("plain one")
    app.expect(app.raw("voiceover next") == "error: voiceover is off", "a reader that is off reads nothing")
    without(app)
    app.tap_text("Order")
    app.cmd("voiceover on")
    order(app)
    focus(app)
    acts(app)
    kit(app)
    turns(app)
    app.cmd("voiceover off")
    app.expect(app.raw("voiceover focused") == "error: voiceover is off", "off")


def elements(app):
    app.settle()
    return json.loads(app.cmd("voiceover elements"))


def without(app):
    """Documented: with no reader the state is false or nil, also after an app has set it."""
    app.tap_text("Focus")
    app.tap_text("To city")
    app.wait_text("on nothing, alarm no, switch no")


def order(app):
    app.wait_for("the first element", lambda: app.cmd("voiceover focused") == "first")
    want = ["first", "inner a", "inner b", "plain one", "one, two", "Volume", "Volume", "plain two", "last"]
    app.expect(elements(app)[:9] == want, elements(app))
    app.expect([app.cmd("voiceover next") for _ in range(2)] == ["inner a", "inner b"], "next")
    app.expect(app.cmd("voiceover previous") == "inner a", "previous")
    app.cmd("voiceover focus first")
    app.expect(app.cmd("voiceover previous") == "end", "before the first")
    app.expect(app.raw("voiceover focus nobody hears") == "not found: nobody hears", "hidden")


def focus(app):
    app.tap_text("Focus")
    app.cmd("voiceover focus name")
    app.wait_text("on name, alarm no, switch no")
    app.expect(app.cmd("voiceover next") == "city", "city")
    app.wait_text("on city, alarm no, switch no")
    app.cmd("voiceover next")
    app.wait_text("on nothing, alarm no, switch no")
    app.expect(app.cmd("voiceover focused") == "To city", "the button")
    app.cmd("voiceover activate")  # the app puts the cursor on another element
    app.wait_text("on city, alarm no, switch no")
    app.expect(app.cmd("voiceover focused") == "city", "moved by the app")
    app.cmd("voiceover focus Alarm")
    app.cmd("voiceover activate")  # one that comes with the same change
    app.wait_text("on nothing, alarm yes, switch no")
    app.expect(app.cmd("voiceover focused") == "fire", "a view that has just come")
    app.tap_text("Calm")
    app.no_text("fire")
    app.wait_text("on nothing, alarm no, switch no")
    app.tap_text("Second")
    app.wait_text("there")
    app.expect(app.cmd("voiceover focused") == "default place", app.cmd("voiceover focused"))
    app.expect(elements(app) == ["in the sheet", "default place", "there", "Close"], elements(app))
    app.cmd("voiceover next")
    app.wait_text("not there")
    app.tap_text("Close")
    app.no_text("in the sheet")


def acts(app):
    app.tap_text("Acts")
    app.cmd("voiceover focus map")
    app.cmd("voiceover zoom in")
    app.wait_text("scale 1.5 at 0.25,0.5 50,50")
    app.cmd("voiceover zoom out")
    app.wait_text("scale 1.0 at 0.25,0.5 50,50")
    app.cmd("voiceover focus halves")
    app.cmd("voiceover activate")
    app.wait_text("right 1")
    app.tap_text("halves")  # `tap-text` taps there too
    app.wait_text("right 2")
    app.cmd("voiceover focus level")
    app.cmd("voiceover increment")
    app.wait_text("level is 6")
    app.cmd("voiceover decrement")
    app.wait_text("level is 5")
    app.cmd("voiceover action Reset")
    app.wait_text("reset")
    app.cmd("voiceover escape")
    app.wait_text("escaped")
    app.expect(app.raw("voiceover zoom in") == "unhandled", "no zoom")
    app.cmd("voiceover focus Press")
    app.expect(app.raw("voiceover increment") == "error: not adjustable", "a button")
    app.cmd("voiceover activate")
    app.wait_text("pressed")
    app.cmd("voiceover focus row 0")
    before = app.find("row 0").rect
    app.expect(app.cmd("voiceover scroll down") == "ok", "a page")
    app.settle()
    now = app.find("row 0")
    app.expect(not now or now.rect != before, "the list has moved")
    app.cmd("voiceover focus row 5")
    app.cmd("voiceover scroll up")
    app.wait_for("back", lambda: (app.find("row 0") or app.find("map")).rect == before)
    app.cmd("voiceover focus row 0")
    app.cmd("voiceover scroll up")  # at the edge already: the app's to do
    app.wait_text("edge top")
    app.cmd("voiceover scroll right")
    app.wait_text("edge trailing")


def turns(app):
    app.tap_text("Turns")
    app.wait_text("who 0")
    app.expect(elements(app)[1:5] == ["either", "Word", "Word", "b"], elements(app))
    app.cmd("voiceover focus either")
    app.wait_text("who 1")
    app.cmd("voiceover on")  # it is already
    app.settle()
    app.expect(app.cmd("voiceover focused") == "either", "the cursor stays")
    app.cmd("voiceover action Turn")
    app.wait_text("who 2")
    app.expect(elements(app)[1:5] == ["either", "Word", "a", "Word"], elements(app))
    app.cmd("voiceover focus Word")
    app.wait_text("who 0")
    app.cmd("voiceover focus twin")
    app.expect([app.cmd("voiceover next") for _ in range(3)] == ["twin", "single", "slide"], "past two that are alike")
    app.expect(app.raw("voiceover increment") == "error: not enabled", "a disabled slider")
    app.expect(app.raw("voiceover incremnt").startswith("error: voiceover ["), "a word that is none")


def kit(app):
    app.tap_text("Kit")
    app.expect(elements(app)[:3] == ["south", "north", "Show panel"], elements(app))  # as the app has them, not as they lie
    app.cmd("voiceover focus south")
    app.cmd("voiceover next")
    app.cmd("voiceover activate")
    app.wait_text("+south -south +north !north true")
    app.cmd("voiceover focus Show panel")
    app.cmd("voiceover activate")
    app.wait_for("the panel", lambda: app.cmd("voiceover focused") == "panel")
    app.expect(elements(app)[:2] == ["panel", "Close panel"] and "south" not in elements(app), elements(app))
    app.cmd("voiceover focus Close panel")
    app.cmd("voiceover activate")
    app.wait_for("the element that the app names", lambda: app.cmd("voiceover focused") == "north")
    app.expect(app.cmd("voiceover magic-tap") == "ok", "a controller does what is for the whole screen")
    app.wait_text("magic")
    app.cmd("voiceover focus steps")
    app.cmd("voiceover increment")
    app.wait_text("steps 1")
    app.cmd("voiceover decrement")
    app.wait_text("steps 0")
    app.cmd("voiceover focus Jump")
    app.cmd("voiceover activate")
    app.wait_for("the button that is far down", lambda: app.cmd("voiceover focused") == "Far end")
    app.cmd("voiceover activate")
    app.wait_text("far pressed")
    # A controller comes over the element with the cursor, which is not there then, and its buttons are not pressed through it
    app.cmd("voiceover focus Present")
    app.cmd("voiceover activate")
    app.wait_for("the new screen", lambda: app.cmd("voiceover focused") == "Go back")
    app.expect(elements(app) == ["Go back"], elements(app))
    app.cmd("voiceover activate")
    app.wait_for("the old screen", lambda: app.cmd("voiceover focused") == "south")
