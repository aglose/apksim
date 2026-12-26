#!/usr/bin/env python3
"""Check a screenshot of the Wear fixture's CounterTile: the app's own drawable is there, and the buttons' corners are round.

The others are of its CounterWidget, in the large container and in a tile's place: its background fills that, and it has text."""
import sys

from png_pixels import read_png

w, h, pixel = read_png(sys.argv[1])
colors = {"mark": (0, 255, 0, 255), "button": (0x15, 0x46, 0x61, 255)}
found = {name: [(x, y) for y in range(h) for x in range(w) if pixel(x, y) == color] for name, color in colors.items()}

# 40 x 20 dp at the watch's density of 2.
if len(found["mark"]) != 80 * 40:
    sys.exit(f"the tile's image, a drawable of the app's: {len(found['mark'])} green pixels, expected {80 * 40}")
if not found["button"]:
    sys.exit("no button on the tile")
top = min(y for _, y in found["button"])
row = [x for x, y in found["button"] if y == top + 14]
left, right = min(row), max(row)
if pixel(left, top) == colors["button"] or pixel(right, top) == colors["button"]:
    sys.exit("the button's corners are square: the tile's outlines are not clipped")
print(f"tile screenshot: {w}x{h}, the app's image and round buttons")

# Left, top, right and bottom at a density of 2 on a screen of 227 dp, each to the pixel or two it is rounded to.
places = {"large": (23, 99, 429, 354), "tile": (45, 115, 407, 374)}
for (name, place), file in zip(places.items(), sys.argv[2:]):
    w, h, pixel = read_png(file)
    background = [(x, y) for y in range(h) for x in range(w) if pixel(x, y) == (0, 0x60, 0, 255)]
    if not background:
        sys.exit(f"the {name} widget's background is not drawn")
    left, top = (min(p[i] for p in background) for i in (0, 1))
    right, bottom = (max(p[i] for p in background) for i in (0, 1))
    if any(abs(a - b) > 2 for a, b in zip((left, top, right, bottom), place)):
        sys.exit(f"the {name} widget is at {(left, top, right, bottom)}, expected {place}")
    # Inside the round screen, and outside a corner of 26 dp.
    if any(pixel(x, y) != (0, 0, 0, 255) for x in (left + 13, right - 13) for y in (top + 13, bottom - 13)):
        sys.exit(f"the {name} widget's corners are square")
    if not any(pixel(x, y) == (255, 255, 255, 255) for y in range(top, bottom) for x in range(left, right)):
        sys.exit(f"the {name} widget has no white text")
    if name == "tile":
        # The name: on one line, in the middle of the screen, 6 dp and more above the widget.
        name_at = [(x, y) for y in range(top - 12) for x in range(w) if pixel(x, y) == (255, 255, 255, 255)]
        if not name_at or min(y for _, y in name_at) < 62 or abs(min(x for x, _ in name_at) + max(x for x, _ in name_at) - w) > 6:
            sys.exit("the name is not where a watch has it above a widget in a tile's place")
    print(f"{name} widget screenshot: in its place, with round corners and text")
