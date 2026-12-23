#!/usr/bin/env python3
"""Check a screenshot of the Wear fixture's CounterTile: the app's own drawable is there, and the buttons' corners are round."""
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
