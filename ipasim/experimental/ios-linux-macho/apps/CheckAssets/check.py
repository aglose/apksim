"""Asset catalogs: scales, dark variants, every compression, caps, templates, colours, data, and pictures named in a
nib."""

import re

RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 200, 0), (0, 0, 255), (255, 255, 255)
METHODS = ["raw", "rle", "zip", "lzvn", "lzfse", "palette", "deepmap2", "deepmap2-palette"]


def scale_of(app):
    return float(re.search(r"@([\d.]+)x", app.cmd("display"))[1])


def looks(app, points):
    """Compares pixels, given by points of the screen, in one screenshot."""
    s = scale_of(app)
    width, height, channels, rows = app.pixels()
    for what, x, y, colour in points:
        at = int(x * s) * channels
        got = tuple(rows[int(y * s)][at:at + 3])
        app.expect(all(abs(a - b) <= 3 for a, b in zip(got, colour)), f"{what} at {x},{y}: {got} instead of {colour}")


def notes(app):
    text = app.wait_for("the notes", lambda: next((n.text for n in app.nodes() if n.text.startswith("flag: ")), None))
    return dict(line.split(": ", 1) for line in re.split(r"\n|\\n", text))


def check(app):
    app.wait_text("Stickers")
    app.settle()
    app.shot("light")
    n = notes(app)
    for what, value in {
        "flag": "{40, 40} @2",
        "flag.png": "found",
        "flag at 1x": "{40, 40} @1",
        "bubble": "{5, 5, 5, 5} stretch",
        "shadow": "{2, 4, 6, 8}",
        "modes": "heart 2, flag 0",
        "accent": "1.0 0.0 0.5 1.0 or 0.0 0.5 1.0 1.0",
        "paper": "0.5 0.5 0.5 0.5",
        "data": "public.json flag+mood+heart",
        "motto": "Stick to it",
        "unknown names": "nil",
        "nib": "mood yes, heart yes",
    }.items():
        app.expect(n.get(what) == value, f"{what}: {n.get(what)!r} instead of {value!r}")

    points = []
    for i, method in enumerate(METHODS):
        x, y = 20 + i % 4 * 60, 130 + i // 4 * 60
        points += [
            (method, x + dx, y + dy, c)
            for dx, dy, c in ((10, 10, RED), (30, 10, GREEN), (10, 30, BLUE), (30, 30, WHITE))
        ]
    for i, (what, colour) in enumerate({"flag": GREEN, "gray": (128, 128, 128), "photo": (255, 128, 0), "device": GREEN,
                                        "loose": BLUE, "shadow": GREEN}.items()):
        points.append((what, 40 + i * 60, 270, colour))
    points.append(("plain gray", 280, 150, (100, 100, 100)))
    points += [("drawn", 320 + dx, 310 + dy, c)
               for dx, dy, c in ((5, 5, WHITE), (20, 20, RED), (40, 20, GREEN), (20, 40, BLUE), (40, 40, WHITE))]
    looks(
        app,
        points
        + [
            ("bubble's corner", 22, 312, RED),
            ("bubble's edge", 120, 312, RED),
            ("bubble's middle", 210, 340, BLUE),
            ("heart in its tint", 100, 90, (0, 204, 0)),
            ("mood", 40, 90, (255, 220, 0)),
            ("accent", 270, 340, (255, 0, 128)),
        ],
    )

    # The appearance of the window, then of the system: the same views show the other variant.
    app.tap_text("Lights")
    app.wait_text("Night")
    app.settle()
    app.shot("dark")
    looks(app, [("mood at night", 40, 90, (20, 30, 90)), ("accent at night", 270, 340, (0, 128, 255))])
    app.tap_text("Lights")
    app.wait_text("Day")
    app.settle()
    looks(app, [("mood by day", 40, 90, (255, 220, 0))])

    app.quit()
    app.args = ["--device", "393x852@3", "--appearance", "dark"]
    app.launch()
    app.wait_text("Stickers")
    app.settle()
    app.shot("3x")
    app.expect(notes(app)["flag"] == "{40, 40} @3", f"flag at 3x: {notes(app)['flag']}")
    looks(app, [("flag at 3x", 40, 270, BLUE), ("mood in a dark system", 40, 90, (20, 30, 90))])
