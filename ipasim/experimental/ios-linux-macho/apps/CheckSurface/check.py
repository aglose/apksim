"""IOSurfaces: their numbers, and the pictures of layers whose contents they are, one of which Metal fills again and again."""


def check(app):
    app.wait_text("Checks passed", seconds=60)
    app.expect(app.gaps() == set(), app.tail())
    app.settle()
    app.keep("view")

    def at(name, y=.5, x=.5):
        w, h, ch, px = app.pixels()
        a, b, c, d = app.find(name).rect
        row, col = int(b + (d - b) * y), int(a + (c - a) * x)
        return tuple(px[row][col * ch:col * ch + 3])

    def expect(name, want, y=.5):
        got = at(name, y)
        app.expect(all(abs(p - q) <= 2 for p, q in zip(got, want)), f"{name}: {got}, not {want}")

    expect("two colours", (255, 0, 0), .2)
    expect("two colours", (0, 0, 255), .8)
    expect("half", (127, 255, 127))
    expect("halves", (255, 128, 0))
    left = at("group glass", x=.25)
    right = at("group glass", x=.75)
    app.expect(left[0] > 245 and 132 < left[2] < 160 and right[2] > 245 and 132 < right[0] < 160,
               f"glass over red and blue in a fading group: {left}, {right}")
    material = at("material")
    app.expect(all(190 <= c <= 220 for c in material), f"light material over black: {material}")
    expect("fading material", tuple(c // 2 for c in material))
    expect("fading glass", (255, 13, 13))
    expect("masked material", material)
    expect("masked material", (0, 0, 0), .05)
    # Projection and cropping change the blur kernel's coverage near the edges.
    for name in ("tilted material", "material snapshot"):
        sample = at(name)
        app.expect(all(190 <= c <= 220 for c in sample), f"{name}: {sample}")
    # Reflections blur several downsampled tiles. The material must brighten
    # the black source in the reflection, with no white gap beside the source.
    center = at("reflected material")
    reflected = at("reflected material", x=.08)
    app.expect(all(190 <= c <= 230 for c in center) and all(100 <= c <= 225 for c in reflected),
               f"material and its reflection: {center}, {reflected}")
    x, y = ((p + q) // 2 for p, q in zip(app.find("Next").rect[:2], app.find("Next").rect[2:]))
    for want in ((255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 0)):
        expect("own", want)
        app.cmd(f"tap {x} {y}")
        app.settle()
