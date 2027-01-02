"""Turntable: a music player whose clock runs while it is used, so nothing here waits for a still screen while it plays."""
import re
import time

ARGS = ["--locale", "en_US"]
GAPS = {"SwiftUI symbolEffect(.variableColor): the layers of the symbol are dimmed together"}


def press(app, text):
    """The last one with this name: the pages behind the player come before it."""
    app.wait_text(text)
    a, b, c, d = [n.rect for n in app.nodes() if text in (n.text, n.desc)][-1]
    app.cmd(f"tap {(a + c) // 2} {(b + d) // 2}")


def rect(app, text):
    return app.wait_text(text).rect


def seconds(app):
    """What the time under the bar says."""
    def look():
        nodes = app.nodes()
        at = next((n.rect for n in nodes if n.id == "elapsed"), None)
        return next((n.text for n in nodes if n.rect == at and ":" in n.text), None)  # the text is a node in the one that is named

    m, s = app.wait_for("the time", look).split(":")
    return int(m) * 60 + int(s)


def listens(app):
    app.wait_text("Recently Added")
    app.wait_text("69:10")
    a, b, c, d = rect(app, "Low Tide")
    app.cmd(f"drag 600 {b - 200} 200 {b - 200} 900")  # one album on, slowly
    app.settle()
    app.expect(abs(rect(app, "Attic Songs")[0] - 32) < 4, f"the row does not stand at an album: {rect(app, 'Attic Songs')}")
    app.cmd(f"swipe 200 {b - 200} 720 {b - 200}")
    app.settle()
    app.tap_text("Low Tide")
    app.wait_text("Harbour")
    press(app, "Play Low Tide")
    app.wait_text("Pause")
    app.wait_text("Playing")
    # The first piece lasts four seconds: the second one follows by itself.
    app.wait_for("the next piece", lambda: sum(n.text == "Buoy" for n in app.nodes()) == 2, 15)


def widest(app):
    """The cover in the large player; the page of the album, which has one too, is behind it."""
    return max((n.rect[2] - n.rect[0] for n in app.nodes() if n.desc == "Cover of Low Tide"), default=0)


def opens(app):
    y = rect(app, "Pause")
    app.cmd(f"tap 300 {(y[1] + y[3]) // 2}")
    app.wait_text("Sleep Timer")
    app.wait_for("the colours from the very top on", lambda: app.pixel(8, 8)[2] > 60)
    app.wait_for("the large cover", lambda: widest(app) > 500)
    press(app, "Pause")
    app.wait_text("Play")
    app.settle()
    a, b, c, d = rect(app, "Position")
    at = seconds(app)
    app.tap((a + c) / 2, (b + d) / 2)
    app.expect(90 <= seconds(app) <= 95, f"not at the middle of 3:05: {seconds(app)}, before {at}")
    app.cmd(f"drag {(a + c) // 2} {(b + d) // 2} {a + (c - a) // 10} {(b + d) // 2} 400")
    app.settle()
    app.expect(16 <= seconds(app) <= 21, f"not at a tenth of 3:05: {seconds(app)}")
    app.tap_text("Previous")
    app.expect(seconds(app) == 0, "the piece does not begin again")
    app.tap_text("Repeat Off")
    app.tap_text("Repeat All")
    app.wait_text("Repeat One")


def queues(app):
    app.tap_text("Queue")
    app.wait_text("Up Next")
    app.wait_text("Salt")
    app.wait_for("the cover making room", lambda: widest(app) < 500)  # the one that is left belongs to the page behind
    app.tap_text("Next")
    app.wait_text("Nothing after this")
    app.tap_text("Queue")
    app.wait_for("the cover", lambda: widest(app) > 500)


def sleeps(app):
    press(app, "Play")
    app.wait_text("Pause")
    place = rect(app, "Sleep Timer")
    press(app, "Sleep Timer")
    time.sleep(1)
    press(app, "In 10 Seconds")

    def left():
        """What the button says where it said Sleep Timer: the place in the piece is a time like it, elsewhere."""
        for n in app.nodes():
            m = re.match(r"0:(\d\d)$", n.text or n.desc)
            if m and n.rect[1] < place[3] and place[1] < n.rect[3] and n.rect[0] < place[2] and place[0] < n.rect[2]:
                return int(m[1])
    first = app.wait_for("the time that is left", left)
    app.expect(first <= 10, f"more than was chosen: {first}")
    app.no_text("Sleep Timer")
    app.wait_for("less time left", lambda: (left() or first) < first)
    app.wait_text("Play", 20)
    app.settle()
    app.wait_text("Sleep Timer")
    w, h = app.pixels()[:2]
    app.cmd(f"swipe {w // 2} 300 {w // 2} {h - 200}")  # pulled down
    app.settle()
    app.no_text("Sleep Timer")
    app.wait_text("Salt")


def searches(app):
    app.tap_text("Search")
    app.wait_text("Clover")
    app.wait_text("Salt")
    app.tap_text("Tracks and Artists")
    app.type("lind")
    app.no_text("Buoy")
    app.wait_text("Ladder")
    press(app, "Clover")
    app.wait_for("the piece in the small player", lambda: sum(n.text == "Clover" for n in app.nodes()) == 2)
    press(app, "Pause")
    app.settle()


def check(app):
    for step in (listens, opens, queues, sleeps, searches):
        step(app)
