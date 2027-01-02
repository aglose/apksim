"""A menu behind the screens (SWRevealViewController), a carousel (iCarousel), a calendar (FSCalendar) and drawers
(MMDrawerController)."""
import re
import time


def check(app):
    def events(since=0):
        return [l.split("ev: ", 1)[1] for l in app.log[since:] if "ev: " in l]

    def after(command, *expected):
        """What the app says because of a command, once all is at rest."""
        start = len(app.log)
        app.cmd(command)
        app.settle()
        for e in expected:
            app.expect(e in events(start), f"{command}: {e!r} is missing in {events(start)}")

    def rect(text):
        return next((n.rect for n in app.nodes() if n.text == text), None)

    def drag(x, y, to, up=True):
        app.cmd(f"touch down {x} {y}")
        for i in range(1, 11):
            app.cmd(f"touch move {x + (to - x) * i // 10} {y}")
        if up:
            for x in (to + 1, to):  # it hardly moves at the end, so nothing is thrown
                time.sleep(0.15)
                app.cmd(f"touch move {x} {y}")
            app.cmd(f"touch up {to} {y}")
            app.settle()

    # Cards in three dimensions: those beside the middle one are turned away, so they are narrower and come nearer.
    app.wait_text("Card 0")
    app.settle()
    app.shot("flow")
    after("swipe 500 500 300 500 200")
    n = int(app.wait_text(re.compile("^Card ")).text[5:])
    app.expect(1 <= n <= 5, f"the flick went to card {n}")
    after("tap-text Go to 7", "rests at 7")
    app.wait_text("Card 7")
    left, _, right, _ = rect("7")
    app.expect((left, right) == (233, 553), f"the card in the middle is at {left} to {right}")
    for kind in ("Line", "Ring", "Drum", "Wheel", "Time"):
        app.tap_text(kind)
        app.shot(kind.lower())
    app.tap_text("Line")
    drag(600, 500, 250)  # one card and a little: it goes on to the next whole one
    app.wait_text("Card 8")
    after("tap 760 500", "card 9")
    app.wait_text("Card 9")
    app.tap_text("Take away")
    app.settle()
    app.expect(rect("9") is None and rect("10")[0] == 233, f"the next card takes its place: {rect('10')}")

    # The menu: by its button, by a finger on the bar that lets go too early and then far enough, and closed by a tap.
    after("tap-text Menu", "menu open")
    app.shot("menu")
    app.expect(rect("Cards")[0] == 520, f"the screen has moved away: {rect('Cards')}")
    after("tap 700 1200", "menu closed")
    drag(100, 160, 250)
    app.expect(rect("Cards")[0] < 400, "let go too early")
    drag(100, 160, 600)
    app.expect(events()[-1] == "menu open", str(events()[-3:]))

    # The calendar folds into a week and back, by its button and by a finger, and turns its pages.
    after("tap-text To Days", "menu closed")
    app.wait_text("March 2024")
    app.expect(abs(sum(rect("March 2024")[::2]) - 786) <= 2, f"the month is in the middle: {rect('March 2024')}")
    app.shot("days")
    left, top, right, bottom = rect("5")
    own = app.pixel((left + right) // 2 - 20, (top + bottom) // 2 - 20)
    app.expect(own == (0, 255, 0), f"the day with a colour of its own: {own}")
    after("tap-text 14", "day 2024-03-14")
    app.wait_text("2024-03-14, 1:00")
    month = rect("2024-03-14, 1:00")[1]
    after("tap-text Fold")
    week = rect("2024-03-14, 1:00")[1]
    app.expect(week < month - 200 and rect("28") is None, f"a week is lower than a month: {week}, {month}")
    app.shot("week")
    after("swipe 600 330 200 330 200", "page 2024-03-17 week")
    after("swipe 400 800 400 1200 200")
    app.expect(rect("2024-03-14, 1:00")[1] == month, "it is as high as before")
    after("swipe 600 500 200 500 200", "page 2024-04-01 month")
    app.wait_text("April 2024")
    after("swipe 400 1500 400 1100 200")
    app.expect(rect("2024-03-14, 1:00")[1] == week, "folded by a finger")

    # Drawers: a door on the left, a slower one on the right, opened by button-less fingers and closed by a choice.
    app.tap_text("Menu")
    app.tap_text("To Drawers")
    app.wait_text("Middle")
    app.settle()
    drag(30, 900, 300, up=False)
    app.shot("door")
    app.cmd("touch up 500 900")
    app.settle()
    app.wait_text("Left 2")
    app.expect(rect("Middle")[0] == 480, f"the middle is at {rect('Middle')}")
    app.shot("left")
    after("tap-text Left 2", "closed 1", "Left is gone")
    drag(760, 900, 300)
    app.shot("right")
    app.wait_text("Right 4")
    after("tap 100 900", "Right is gone")
    came = [e for e in events() if "comes" in e]
    app.expect(came == ["Left comes", "Right comes"], str(came))
    after("tap-text Done", "back")

    # On its side, and at night.
    app.cmd("rotate landscape")
    app.settle()
    app.shot("landscape")
    app.wait_text("April 2024")
    app.cmd("rotate portrait")
    app.cmd("appearance dark")
    app.settle()
    app.shot("night")
