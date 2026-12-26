#!/usr/bin/env python3
"""Check a screenshot of the Wear fixture's PlainFace: SCREENSHOT BACKGROUND BAR [SLOT...], colours as RRGGBB. BAR is the colour where
the bar is or would be. Each SLOT (left, right) shows a complication; the other one shows none."""
import sys

from png_pixels import read_png

file, background, bar, *slots = sys.argv[1:]
w, h, pixel = read_png(file)
places = {"background": (.5, .05, background), "bar": (.5, .2, bar)}
for slot, x in (("left", .22), ("right", .57)):
    places[slot] = (x, .67, "FFFFFF" if slot in slots else background)
for what, (x, y, wanted) in places.items():
    got = "%02X%02X%02X" % tuple(pixel(int(w * x), int(h * y))[:3])
    if got != wanted:
        sys.exit(f"{file}: {what} is {got}, expected {wanted}")
print(f"watch face screenshot: {w}x{h}, background {background}, bar {bar}, complications: {' '.join(slots) or 'none'}")
