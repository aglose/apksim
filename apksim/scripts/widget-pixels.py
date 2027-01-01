#!/usr/bin/env python3
"""Check a screenshot of the home screen with the test app's widgets: their corners are round, as a launcher makes them."""
import sys

from png_pixels import read_png

w, h, pixel = read_png(sys.argv[1])
background = (0xF7, 0xF2, 0xFA, 255)
ys = [y for y in range(h) if any(pixel(x, y) == background for x in range(0, w, 4))]
if not ys:
    sys.exit("no widget's background is drawn")
starts = [y for y in ys if y - 1 not in ys]
if len(starts) != 2:
    sys.exit(f"expected two widgets, one above the other: they start at {starts}")
for top in starts:
    bottom = next(y for y in range(top, h + 1) if y not in ys) - 1
    row = [x for x in range(w) if pixel(x, (top + bottom) // 2) == background]
    left, right = min(row), max(row)
    # 16 dp are 32 pixels at the phone's density of 2: 4 from both edges is outside, 16 from both is inside.
    corners = [(x, y) for x in (left, right) for y in (top, bottom)]
    if any(pixel(x, y) == background for x, y in ((x - 4 if x == right else x + 4, y - 4 if y == bottom else y + 4) for x, y in corners)):
        sys.exit(f"the corners of the widget at {left},{top} are square")
    if any(pixel(x - 16 if x == right else x + 16, y - 16 if y == bottom else y + 16) != background for x, y in corners):
        sys.exit(f"the corners of the widget at {left},{top} are cut off")
print("widget screenshot: round corners")
