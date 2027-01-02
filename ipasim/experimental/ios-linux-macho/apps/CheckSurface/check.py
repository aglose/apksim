"""IOSurfaces: their numbers, and the pictures of layers whose contents they are, one of which Metal fills again and again."""


def check(app):
    app.wait_text("Checks passed", seconds=60)
    app.expect(app.gaps() == set(), app.tail())
    app.settle()
    app.keep("view")

    def at(name, y=.5):
        w, h, ch, px = app.pixels()
        a, b, c, d = app.find(name).rect
        row, col = int(b + (d - b) * y), (a + c) // 2
        return tuple(px[row][col * ch:col * ch + 3])

    def expect(name, want, y=.5):
        got = at(name, y)
        app.expect(all(abs(p - q) <= 2 for p, q in zip(got, want)), f"{name}: {got}, not {want}")

    expect("two colours", (255, 0, 0), .2)
    expect("two colours", (0, 0, 255), .8)
    expect("half", (127, 255, 127))
    expect("halves", (255, 128, 0))
    x, y = ((p + q) // 2 for p, q in zip(app.find("Next").rect[:2], app.find("Next").rect[2:]))
    for want in ((255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 0)):
        expect("own", want)
        app.cmd(f"tap {x} {y}")
        app.settle()
