#!/usr/bin/env python3
"""Rewrites the pictures and the font in assets/ (committed; needs fontTools, ffmpeg and cwebp).
  quad.png|jpg|webp  64x64 in four flat 32x32 colours: red, green / blue, yellow (as shown, from the top left)
  blink.gif          two 32x32 frames, magenta then cyan, 200 ms each, for ever
  fixture-blocks.ttf 'A' fills the em square, 'B' its lower half: text in it is countable pixels"""
import os, struct, subprocess, zlib
from pathlib import Path
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

out = Path(__file__).resolve().parent / "assets"
RED, GREEN, BLUE, YELLOW = (220, 40, 40), (40, 180, 60), (40, 70, 220), (240, 200, 30)


def png(path, w, h, at):
    raw = b"".join(b"\0" + b"".join(bytes(at(x, y)) for x in range(w)) for y in range(h))
    chunk = lambda t, b: struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


png(out / "quad.png", 64, 64, lambda x, y: ((RED, GREEN), (BLUE, YELLOW))[y >= 32][x >= 32])
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", out / "quad.png", "-q:v", "1", "-pix_fmt", "yuvj444p",
                "-bitexact", out / "quad.jpg"], check=True)
subprocess.run(["cwebp", "-quiet", "-lossless", out / "quad.png", "-o", out / "quad.webp"], check=True)
frames = []
for i, c in enumerate(((255, 0, 255), (0, 255, 255))):
    frames.append(out / f"blink{i}.png")
    png(frames[-1], 32, 32, lambda x, y: c)
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", "5", "-i", out / "blink%d.png", "-filter_complex",
                "split[a][b];[a]palettegen=reserve_transparent=0[p];[b][p]paletteuse=dither=none", "-loop", "0", "-bitexact", out / "blink.gif"], check=True)
for f in frames:
    os.remove(f)


def box(top):
    pen = TTGlyphPen(None)
    pen.moveTo((0, 0)); pen.lineTo((0, top)); pen.lineTo((1000, top)); pen.lineTo((1000, 0)); pen.closePath()
    return pen.glyph()


os.environ["SOURCE_DATE_EPOCH"] = "0"
fb = FontBuilder(1000, isTTF=True)
fb.setupGlyphOrder([".notdef", "space", "A", "B"])
fb.setupCharacterMap({32: "space", 65: "A", 66: "B"})
fb.setupGlyf({".notdef": TTGlyphPen(None).glyph(), "space": TTGlyphPen(None).glyph(), "A": box(1000), "B": box(500)})
fb.setupHorizontalMetrics({g: (1000, 0) for g in (".notdef", "space", "A", "B")})
fb.setupHorizontalHeader(ascent=1000, descent=0)
fb.setupNameTable({"familyName": "FixtureBlocks", "styleName": "Regular"})
fb.setupOS2(sTypoAscender=1000, sTypoDescender=0, usWinAscent=1000, usWinDescent=0)
fb.setupPost()
fb.save(out / "fixture-blocks.ttf")
