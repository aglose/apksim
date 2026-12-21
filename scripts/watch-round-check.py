#!/usr/bin/env python3
"""Compare a watch's shot --round with the plain shot taken immediately afterwards."""
import sys

from png_pixels import read_png


w, h, masked = read_png(sys.argv[1])
width, height, plain = read_png(sys.argv[2])
if w != h or (w, h) != (width, height):
    sys.exit(f"unexpected watch dimensions: round {w}x{h}, plain {width}x{height}")
if plain(0, 0)[3] != 255 or plain(w // 2, h // 2)[3] != 255:
    sys.exit("expected an opaque app frame after shot --round")

# Compare pixel centres, including both sides of the circular boundary.
for y in range(h):
    for x in range(w):
        inside = (2 * x + 1 - w) ** 2 + (2 * y + 1 - h) ** 2 <= w ** 2
        expected = plain(x, y) if inside else (0, 0, 0, 0)
        if masked(x, y) != expected:
            sys.exit(f"watch pixel {x},{y}: expected {expected}, got {masked(x, y)}")
print(f"watch screenshots: {w}x{h}, transparent outside the circle, unchanged inside")
