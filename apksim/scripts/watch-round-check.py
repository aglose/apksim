#!/usr/bin/env python3
"""Check a watch's default screenshot, optionally against a raw shot taken immediately afterwards."""
import sys

from png_pixels import read_png


w, h, masked = read_png(sys.argv[1])
if w != h:
    sys.exit(f"unexpected watch dimensions: round {w}x{h}")

if len(sys.argv) == 2:
    if masked(w // 2, h // 2)[3] != 255:
        sys.exit("expected an opaque center pixel in round capture")
    for y in range(h):
        for x in range(w):
            inside = (2 * x + 1 - w) ** 2 + (2 * y + 1 - h) ** 2 <= w ** 2
            if not inside and masked(x, y) != (0, 0, 0, 0):
                sys.exit(f"watch pixel {x},{y}: expected (0, 0, 0, 0), got {masked(x, y)}")
    print(f"watch screenshot: {w}x{h}, transparent outside the circle, opaque center")
    sys.exit(0)

width, height, raw = read_png(sys.argv[2])
if (w, h) != (width, height):
    sys.exit(f"unexpected watch dimensions: round {w}x{h}, raw {width}x{height}")
if raw(0, 0)[3] != 255 or raw(w // 2, h // 2)[3] != 255:
    sys.exit("expected an opaque app frame after a round capture")

# Compare pixel centres, including both sides of the circular boundary.
for y in range(h):
    for x in range(w):
        inside = (2 * x + 1 - w) ** 2 + (2 * y + 1 - h) ** 2 <= w ** 2
        expected = raw(x, y) if inside else (0, 0, 0, 0)
        if masked(x, y) != expected:
            sys.exit(f"watch pixel {x},{y}: expected {expected}, got {masked(x, y)}")
print(f"watch screenshots: {w}x{h}, transparent outside the circle, unchanged inside")
