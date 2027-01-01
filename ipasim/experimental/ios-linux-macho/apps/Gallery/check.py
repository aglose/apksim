"""Gallery: the drawn charts have known colours, which are followed from the grid through zoom, filters and files."""
import re
import time

from apptest import read_png

ARGS = ["--locale", "en_US", "--timezone", "UTC"]
BARS = [(191, 191, 191), (191, 191, 0), (0, 191, 191), (0, 191, 0), (191, 0, 191), (191, 0, 0), (0, 0, 191), (16, 16, 16)]
# (204,102,51) below, (51,153,204) above: normal, multiply, screen, overlay, darken, lighten, difference, plus lighter
BLENDS = [(51, 153, 204), (41, 61, 41), (214, 194, 214), (173, 122, 82), (51, 102, 51), (204, 153, 204), (153, 51, 153), (255, 255, 255)]
CLIPS = {(60, 60): (255, 255, 255), (160, 140): (0, 90, 200), (160, 340): (250, 190, 20), (160, 240): (255, 255, 255),
         (360, 120): (220, 40, 60), (580, 240): (255, 255, 255), (540, 300): (40, 160, 90), (480, 240): (20, 20, 20)}


def near(a, b, tolerance=6):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def photo(app):
    return app.wait_for("the photo", lambda: next((n for n in app.nodes() if n.id == "photo"), None))


class Picture:
    """A screenshot addressed by the photo's own pixels."""

    def __init__(self, app, size=(640, 480)):
        self.rect, self.size = photo(app).rect, size
        self.w, self.h, self.ch, self.rows = app.pixels()

    def __getitem__(self, at):
        l, t, r, b = self.rect
        x, y = int(l + at[0] * (r - l) / self.size[0]), int(t + at[1] * (b - t) / self.size[1])
        return tuple(self.rows[y][x * self.ch:x * self.ch + 3])


def expect_colors(app, wanted, what, tolerance=6):
    """{(x, y) in the photo: colour}; waits, as filters work in the background."""
    def wrong():
        picture = Picture(app)
        return {at: (picture[at], c) for at, c in wanted.items() if not near(picture[at], c, tolerance)}
    end = time.time() + 10
    while wrong() and time.time() < end:
        time.sleep(0.2)
    bad = wrong()
    app.expect(not bad, f"{what}: {{place: (is, should be)}} {bad}")


def bars(change=lambda c: c):
    return {(80 * i + 40, 180): change(c) for i, c in enumerate(BARS)}


def zoomed(app):
    return int(re.search(r"(\d+) %$", app.wait_text(re.compile(r"^\d+ of 51, \d+ %$")).text)[1])


def double_tap(app, x, y):
    app.cmd(f"tap {x} {y}")
    app.cmd(f"tap {x} {y}")
    app.settle()


def next_page(app, w, y, wait):
    app.cmd(f"swipe {w - 80} {y} 80 {y} 200")
    app.settle()
    app.wait_text(re.compile(rf"^{wait} of 51, 100 %$"))


def check(app):
    # The grid: sections with headers, three square cells a row, pictures made in the background.
    for text in ("Gallery", "Test Charts", "3 photos", "Scenes", "48 photos"):
        app.wait_text(text)
    first, second, third = (app.wait_text(t).rect for t in ("Colour Bars", "Blend Modes", "Clip & Turn"))
    app.expect(first[1] == second[1] == third[1], f"the first row: {first} {second} {third}")
    app.expect(first[2] - first[0] == first[3] - first[1] == 258, f"a cell of 129 points is {first}")
    app.expect(4 <= second[0] - first[2] <= 6, f"space between cells: {first} {second}")
    l, t, r, b = first
    for i in range(6):  # a thumbnail is the photo's middle: the outer bars are cut off
        x, y = l + (i + 0.5) * (r - l) / 6, t + 60
        app.wait_for(f"bar {i + 1} in the thumbnail", lambda: near(app.pixel(x, y), BARS[i + 1], 8))
    app.settle()
    app.shot("grid")

    # A photo fits the width and is in the middle of the screen, colours exact.
    app.tap_text("Colour Bars")
    app.wait_text("1 of 51, 100 %")
    w, h = app.pixels()[:2]
    l, t, r, b = photo(app).rect
    app.expect(near((l, r, b - t, (t + b) // 2), (0, w, w * 3 // 4, h // 2), 2), f"the photo is at {(l, t, r, b)} of {w}x{h}")
    expect_colors(app, {**bars(), **{(80 * i + 40, 420): (36 * i,) * 3 for i in range(8)}}, "colour bars")
    app.shot("bars")

    # Double tap: two and a half times as large, around the place that was tapped. Again: back.
    x, y = w // 2, h // 2
    double_tap(app, x, y)
    app.wait_text("1 of 51, 250 %")
    _, _, ch, rows = app.pixels()
    for dx, bar in ((-300, 2), (-120, 3), (120, 4), (300, 5)):
        c = tuple(rows[y][(x + dx) * ch:(x + dx) * ch + 3])
        app.expect(near(c, BARS[bar]), f"zoomed, {dx} pixels from the middle: {c}, not {BARS[bar]}")
    app.shot("zoomed")
    app.cmd(f"drag {x} {y} {x + 245} {y} 400")  # a bar's width to the right
    app.settle()
    c = app.pixel(x + 40, y)
    app.expect(near(c, BARS[3]) or near(c, BARS[2]), f"scrolled by about a bar, the middle is {c}")
    double_tap(app, x, y)
    app.wait_text("1 of 51, 100 %")
    app.cmd(f"pinch {x} {y} 150 300 500")
    app.settle()
    app.expect(150 <= zoomed(app) <= 210, f"a pinch to twice the size zoomed to {zoomed(app)} %")
    double_tap(app, x, y)
    app.wait_text("1 of 51, 100 %")

    # Filters, on the bytes.
    app.tap_text("Filter")
    app.wait_text("Sepia")
    app.shot("filter-menu")
    app.tap_text("Invert")
    expect_colors(app, bars(lambda c: tuple(255 - v for v in c)), "inverted bars")
    app.tap_text("Filter")
    app.tap_text("Mono")
    expect_colors(app, bars(lambda c: (round(0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]),) * 3), "grey bars")
    app.tap_text("Filter")
    app.tap_text("Blur")
    expect_colors(app, {**bars(), (80, 180): (191, 191, 96)}, "blurred bars, soft where two meet", 14)
    app.tap_text("Filter")
    app.tap_text("None")
    expect_colors(app, {**bars(), (78, 180): BARS[0], (82, 180): BARS[1]}, "bars without a filter")

    # The next pages: blend modes; clips and transforms.
    next_page(app, w, y, 2)
    app.wait_text("Blend Modes")
    expect_colors(app, {(160 * (i % 4) + 80, 240 * (i // 4) + 120): c for i, c in enumerate(BLENDS)}, "blend modes")
    expect_colors(app, {(8, 8): (204, 102, 51)}, "below the blended squares")
    app.shot("blend")
    next_page(app, w, y, 3)
    expect_colors(app, CLIPS, "clips and transforms")
    app.shot("clip")

    # Written as PNG and JPEG and read back.
    app.tap_text("Info")
    app.wait_text("640 × 480")
    app.wait_text("January 30, 2023")
    app.wait_text("identical")
    mean = float(app.wait_text(re.compile(r"^off by ")).text.split()[-1])
    app.expect(mean < 6, f"JPEG at 0.9 is off by {mean} on average")
    app.wait_text(re.compile(r"^[\d.]+ (KB|bytes)$"))
    app.shot("info")
    exports = app.data / "Documents" / "Exports"
    width, height, ch, rows = read_png((exports / "clip-turn.png").read_bytes())
    app.expect((width, height) == (640, 480), f"the PNG is {width}x{height}")
    for (px, py), c in CLIPS.items():
        app.expect(near(rows[py][px * ch:px * ch + 3], c, 2), f"{px},{py} in the PNG is {tuple(rows[py][px * ch:px * ch + 3])}")
    app.expect((exports / "clip-turn.jpg").read_bytes()[:3] == b"\xff\xd8\xff", "clip-turn.jpg is no JPEG")
    app.tap_text("Done")
    app.no_text("Exported files")

    # A scene: its caption is written over the picture, white on dark sand.
    next_page(app, w, y, 4)
    app.wait_text("Dunes 1")
    picture = Picture(app)
    white = sum(min(picture[x, y]) > 225 for x in range(480, 636) for y in range(425, 470))
    app.expect(100 < white < 4000, f"{white} white pixels where the caption is")
    app.shot("dunes")

    # Back through the custom transition, to the row the photo is in.
    app.cmd("back")
    app.settle()
    app.wait_text("Test Charts")
    app.wait_text("Dunes 1")
    app.no_text(re.compile(r" of 51, "))

    # Down to the end and up again: recycled cells show the photos of their new places.
    for _ in range(12):
        if app.find("Aurora 16"):
            break
        app.cmd(f"swipe {x} {h * 3 // 4} {x} {h // 5} 150")
        app.settle()
    last = app.wait_text("Aurora 16").rect
    app.expect(last[3] <= h, f"the last cell is at {last}")
    l, t, r, b = last
    app.wait_for("the last picture", lambda: len(app.region(l + 20, t + 20, r - 20, b - 20)) > 100, 30)  # behind all it scrolled past
    app.shot("end")
    for _ in range(12):
        if app.find("Colour Bars"):
            break
        app.cmd(f"swipe {x} {h // 4} {x} {h * 4 // 5} 150")
        app.settle()
    l, t, r, b = app.wait_text("Colour Bars").rect
    app.wait_for("the first picture", lambda: near(app.pixel(l + (r - l) / 12, t + 60), BARS[1], 8))

    # Landscape: six in a row.
    app.cmd("rotate left")
    app.settle()
    row = [app.wait_text(t).rect[1] for t in ("Dunes 1", "Harbour 1", "Aurora 1", "Dunes 2", "Harbour 2", "Aurora 2")]
    app.expect(len(set(row)) == 1, f"the first row of scenes in landscape: {row}")
    app.shot("landscape")
