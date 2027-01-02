"""Dials: layers drawn at places that follow from their numbers, the values controls report, and how animations end."""
import datetime
import math
import re
import time

ARGS = ["--timezone", "Asia/Tokyo"]
ENV = {"DIALS_CLOCK": "stopped"}  # a clock that ticks never leaves the screen still for long on a busy machine
TEAL, ORANGE, PINK = (64, 200, 224), (255, 159, 10), (255, 55, 95)  # the system colours, dark


def near(a, b, tolerance=10):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def node(app, text):
    """The view with this label; `nodes` writes an adjustable one as "label (value)"."""
    if isinstance(text, str):
        text = re.compile(rf"^{re.escape(text)}( \(.*\))?$")
    return app.wait_text(text)


def middle(n):
    l, t, r, b = n.rect
    return (l + r) / 2, (t + b) / 2


class Shot:
    def __init__(self, app):
        self.w, self.h, self.ch, self.rows = app.pixels()

    def __call__(self, x, y):
        x, y = round(x), round(y)
        return tuple(self.rows[y][x * self.ch:x * self.ch + 3])


def around(x, y, degrees, distance):
    """A point clockwise from the top."""
    a = math.radians(degrees)
    return x + distance * math.sin(a), y - distance * math.cos(a)


def check_clock(app):
    clock = node(app, "10:09:30")
    x, y = middle(clock)
    r = (clock.rect[2] - clock.rect[0]) / 2
    app.expect(r == 200, f"the clock's radius is {r} pixels")
    tap = f"tap {x:.0f} {y:.0f}"
    app.cmd(tap)
    running = lambda: next(n.desc for n in app.nodes() if re.match(r"^\d\d:\d\d:\d\d$", n.desc))  # noqa: E731
    app.wait_for("the time", lambda: running() != "10:09:30")
    tokyo = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=9)
    shown = running()
    h, m, s = map(int, shown.split(":"))
    off = (h * 3600 + m * 60 + s - tokyo.hour * 3600 - tokyo.minute * 60 - tokyo.second) % 86400
    app.expect(min(off, 86400 - off) <= 5, f"the clock shows {shown}, in Tokyo it is {tokyo:%H:%M:%S}")
    app.wait_for("the next second", lambda: running() != shown, 5)
    app.cmd(tap)
    node(app, "10:09:30")
    app.settle()
    p = Shot(app)
    for hour in range(12):
        c = p(*around(x, y, 30 * hour, 172))
        app.expect(min(c) > 200, f"the mark of {hour} o'clock is {c}")
        c = p(*around(x, y, 30 * hour + 3, 178))
        app.expect(max(c) < 90, f"between the marks after {hour} o'clock it is {c}")
    for minute in (1, 14, 23, 38, 44, 59):
        c = max(p(*around(x + dx, y + dy, 6 * minute, 178)) for dx in (-1, 0, 1) for dy in (-1, 0, 1))
        app.expect(100 < c[0] < 200, f"the mark of minute {minute} is {c}")
    for name, degrees, distance, color in (("hour", 304.5, 70, (255,) * 3), ("minute", 57, 120, (255,) * 3), ("second", 180, 120, ORANGE)):
        found = [p(*around(x + dx, y, degrees, distance)) for dx in (-1, 0, 1)]
        app.expect(any(near(c, color, 30) for c in found), f"the {name} hand at 10:09:30: {found}")
    app.expect(p(x + 60, y - 150)[0] > p(x + 60, y + 150)[0] + 15, "the face is not lighter above")
    app.shot("clock")


def check_gauges(app, values, ring):
    p = Shot(app)
    for name, value in zip(("Processor", "Memory", "Disk"), values):
        n = node(app, f"{name} {value * 100:.0f} %")
        x, y = middle(n)
        side = n.rect[2] - n.rect[0]

        def at(f):
            a = math.radians(135 + 270 * f)
            return x + (side / 2 - 14) * math.cos(a), y + (side / 2 - 14) * math.sin(a)
        for f in (0.02, value / 2, value - 0.04):
            px, py = at(f)
            across = (px - n.rect[0]) / side
            color = {"Processor": (0, 204, 102), "Memory": (26, 128, 255), "Disk": (255, 255 * (1 - across), 0)}[name]
            app.expect(near(p(px, py), color, 14), f"{name} at {f:.2f} of {value} is {p(px, py)}, not {color}")
        for f in (value + 0.07, 0.98):
            if value + 0.05 < f < 1:
                app.expect(near(p(*at(f)), (56, 56, 56)), f"{name}'s track at {f:.2f} of {value} is {p(*at(f))}")
    status = app.wait_for("the status", lambda: app.find(re.compile("refreshed", re.I)))
    x, y = p.w - 40 - 32 - 60, middle(status)[1]
    for turn in (0.03, ring / 2, ring - 0.04):
        c = p(*around(x, y, 360 * turn, 35))
        app.expect(near(c, PINK), f"the ring at {turn:.2f} of {ring:.2f} is {c}")
    c = p(*around(x, y, 360 * (ring + 0.05), 35))
    app.expect(near(c, (64, 205, 24), 16), f"the ring after its end is {c}")


def check_dashboard(app):
    check_clock(app)
    check_gauges(app, (0.25, 0.5, 0.75), 0.5)
    y = middle(node(app, "Not refreshed yet"))[1]
    p = Shot(app)
    left, width = 40, p.w - 80
    for f, color in ((0.1, (0, 0, 255)), (0.24, (0, 0, 255)), (0.5, (0, 128, 128)), (0.76, (0, 255, 0))):
        c = p(left + f * width, y - 70)
        app.expect(near(c, color, 12), f"the banner at {f} is {c}, not {color}")
    app.expect(p(p.w / 2, y - 84 - 6)[1] > 30, f"no glow around the banner: {p(p.w / 2, y - 90)}")
    app.shot("dashboard")

    app.tap_text("Refresh")
    app.wait_text("Refreshed 1×")
    app.settle()
    check_gauges(app, (0.8, 0.3, 0.76), 0.62)
    # Again, and once more while the gauges move: only the last one reports its end.
    app.cmd("tap-text Refresh")
    time.sleep(0.2)
    app.cmd("tap-text Refresh")
    app.wait_text("Refreshed 3×")
    app.settle()
    check_gauges(app, (0.55, 0.6, 0.78), 0.6433)
    app.shot("refreshed")


def check_controls(app):
    app.tap_text("Controls")
    volume = lambda: next((n.text or n.desc for n in app.nodes() if n.id == "volume"), None)  # noqa: E731
    knob = node(app, "Volume")
    x, y = middle(knob)
    r = (knob.rect[2] - knob.rect[0]) / 2
    app.expect(volume() == "50" and r == 180, f"volume {volume()}, knob radius {r}")
    app.shot("controls")

    def turn(what, degrees):
        app.cmd("touch %s %d %d" % (what, *around(x, y, degrees, r * 0.6)))

    turn("down", 90)
    app.wait_for("volume 83 at the right", lambda: volume() == "83")
    for degrees, value in ((45, "67"), (0, "50"), (-45, "33"), (-90, "17"), (-134, "0")):
        turn("move", degrees)
        app.wait_for(f"volume {value} at {degrees} degrees, not {volume()}", lambda: volume() == value, 3)
    turn("move", 134)  # across the gap at the bottom: the knob has reached its end
    time.sleep(0.3)
    app.expect(volume() == "0", f"over the gap the volume went to {volume()}")
    turn("up", 134)
    app.settle()
    c = Shot(app)(*around(x, y, -135, 110))
    app.expect(near(c, TEAL), f"the pointer at 0 is {c}")
    app.tap(x, y)  # the middle has no direction
    app.expect(volume() == "0", f"a tap in the middle set the volume to {volume()}")
    app.tap(*around(x, y, 0, r * 0.6))
    app.wait_for("volume 50 after a tap at the top", lambda: volume() == "50")
    c = Shot(app)(*around(x, y, 0, 110))
    app.expect(near(c, TEAL), f"the pointer at 50 is {c}")

    app.tap_node(node(app, "Mute"))
    app.tap(*around(x, y, 90, r * 0.6))
    app.expect(volume() == "50", f"a disabled knob turned to {volume()}")
    app.tap_node(node(app, "Mute"))
    app.tap(*around(x, y, 90, r * 0.6))
    app.wait_for("volume 83 after unmuting", lambda: volume() == "83")

    # The slider holds an animation in the middle; the ball is drawn where and as it is then.
    l, t, right, b = node(app, "Position").rect
    row = t - 92

    def ball():
        p = Shot(app)
        xs = [x for x in range(48, p.w - 48) if p(x, row)[1] < 12 and max(p(x, row)) > 100]
        app.expect(xs, f"no ball in row {row}")
        return (xs[0] + xs[-1]) / 2, p((xs[0] + xs[-1]) / 2, row)

    def expect_ball(f, what):
        at, color = ball()
        app.expect(abs(at - (48 + 60 + 570 * f)) <= 4, f"{what}: the ball's middle is at {at}, not {48 + 60 + 570 * f}")
        app.expect(near(color, (255 * f, 0, 255 * (1 - f)), 8), f"{what}: the ball's colour is {color}")

    def scrub(a, to):
        thumb = l + 28 + a * (right - l - 56)
        app.cmd(f"drag {int(thumb)} {(t + b) // 2} {int(l + 28 + to * (right - l - 56))} {(t + b) // 2} 400")
        app.settle()
        return int(re.search(r"\d+", app.wait_text(re.compile(r"^At \d+ %$")).text)[0]) / 100

    expect_ball(0, "at first")
    f = scrub(0, 0.5)
    app.expect(0.4 <= f <= 0.6, f"the slider dragged to its middle is at {f}")
    expect_ball(f, "scrubbed")
    app.shot("scrubbed")
    f = scrub(f, 0.8)
    expect_ball(f, "scrubbed on")
    app.tap_text("Reverse")
    app.wait_text("Back at the start")
    app.settle()
    expect_ball(0, "played back")
    f = scrub(0, 0.3)
    expect_ball(f, "scrubbed again")
    app.tap_text("Play")
    app.wait_text("At the end")
    app.settle()
    expect_ball(1, "played to the end")


def check_effects(app):
    app.tap_text("Effects")
    app.wait_text("Ready")
    app.shot("effects")
    box, purple = node(app, "Box"), (153, 51, 255)
    app.tap_text("Shake")
    app.wait_text("Shaken 1×")
    app.tap_text("Shake")
    app.wait_text("Shaken 2×")
    app.tap_text("Pulse")
    app.wait_text("Pulsed 1×")
    app.settle()
    p = Shot(app)
    l, t, r, b = box.rect
    app.expect(near(p(l + 4, (t + b) / 2), purple) and max(p(l - 4, (t + b) / 2)) < 8, "the box is not as before its animations")

    # Eight copies of one dot, each a tenth fainter.
    x, y = middle(node(app, "Loader"))

    def dots(when):
        p = Shot(app)
        for k in range(8):
            c = p(*around(x, y, 45 * k, 80))
            app.expect(near(c, (255 * (1 - 0.1 * k),) * 3, 12), f"dot {k} {when} is {c}")
    dots("at rest")
    app.cmd("tap-text Load")
    app.wait_text("Stop")
    time.sleep(1)
    app.shot("loading")
    app.cmd("tap-text Stop")
    app.wait_text("Load")
    app.settle()
    dots("after the animation was removed")

    # The card, held at 45 degrees: its near edge is on the left, larger than the far one. In points from its middle.
    x, y = middle(node(app, "Front"))
    green, rust = (0, 128, 0), (204, 77, 0)
    at = lambda p, dx, dy: p(x + 2 * dx, y + 2 * dy)  # noqa: E731
    p = Shot(app)
    app.expect(near(at(p, -110, -50), green) and near(at(p, 110, 50), green) and max(at(p, -80, 88)) < 8, "the front of the card")
    app.tap_text("Tilt")
    app.shot("tilted")
    p = Shot(app)
    for dx, dy, there in ((-80, 88, 1), (-80, -88, 1), (-80, 98, 0), (-80, -98, 0), (55, 66, 1), (55, -66, 1), (55, 77, 0),
                          (55, -77, 0), (-98, 0, 1), (-107, 0, 0), (68, 0, 1), (78, 0, 0)):
        c = at(p, dx, dy)
        app.expect(near(c, green) if there else max(c) < 8, f"the tilted card at {dx},{dy} is {c}")
    app.tap_text("Tilt")
    app.tap_text("Flip")
    app.wait_text("Showing the back")
    app.wait_text("Back")
    p = Shot(app)
    app.expect(near(at(p, -110, -50), rust) and near(at(p, 110, 50), rust), f"the back of the card is {at(p, -110, -50)}")
    app.shot("back")
    app.tap_text("Flip")
    app.wait_text("Showing the front")
    app.expect(near(at(Shot(app), -110, -50), green), "the front after two turns")

    # Paper in four colours falls from the top past the buttons and is gone; the app goes on.
    paper = ((255, 59, 48), (255, 204, 0), (52, 199, 89), (0, 122, 255))

    def look(p, top):
        dots = {p(x, y) for y in range(top, 1500, 6) for x in range(0, p.w, 6)}
        return {k for k in paper if any(near(c, k, 12) for c in dots)}

    app.expect(not look(Shot(app), 0), "paper before the party")
    seen, low = set(), set()
    for _ in range(6):  # a slow machine may take the pictures at the wrong moments
        app.cmd("tap-text Party")
        end = time.time() + 4
        while time.time() < end and not (len(seen) == 4 and low):
            p = Shot(app)
            seen |= look(p, 0)
            low |= look(p, 1180)
        if len(seen) == 4 and low:
            break
    app.shot("party")
    app.expect(len(seen) == 4, f"the colours of the paper: {seen}")
    app.expect(low, "no paper below the buttons")
    app.wait_for("the end of the party", lambda: not look(Shot(app), 0))
    app.settle()
    app.tap_text("Shake")
    app.wait_text("Shaken 3×")


def check(app):
    check_dashboard(app)
    check_controls(app)
    check_effects(app)
