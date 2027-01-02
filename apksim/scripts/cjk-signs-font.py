#!/usr/bin/env python3
"""Rebuild art/res/dev/apksim/art/fonts/NotoSansCJK-Signs.ttf: the signs a phone takes from its Chinese font.

  scripts/cjk-signs-font.py [work/runtime/fonts]

A phone looks for a character in its Latin font, then its symbols, then Noto Sans CJK, and only then in its emoji. The
whole CJK font is 18 MB, so ART has only the signs that come from it: card suits, sun, cloud, telephone and a few
technical ones. Characters that Unicode shows as a picture by default stay emoji. Needs fontTools; the font is committed.
"""
import pathlib
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIGNS = [0x2600, 0x2601, 0x260E, 0x261D, 0x2660, 0x2663, 0x2665, 0x2666, *range(0x23BE, 0x23CD)]


def main():
    fonts = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "work/runtime/fonts"
    source = TTFont(fonts / "NotoSansCJK-Regular.ttc", fontNumber=2)  # simplified Chinese, the first in fonts.xml
    cmap, glyphs = source.getBestCmap(), source.getGlyphSet()
    names, outlines, metrics = {}, {}, {}
    for cp in [None, *SIGNS]:
        old, name = (".notdef", ".notdef") if cp is None else (cmap[cp], f"uni{cp:04X}")
        pen = TTGlyphPen(None)
        glyphs[old].draw(Cu2QuPen(pen, 0.5, reverse_direction=True))
        outlines[name] = pen.glyph()
        metrics[name] = (glyphs[old].width, 0)
        if cp is not None:
            names[cp] = name
    font = FontBuilder(source["head"].unitsPerEm, isTTF=True)
    font.setupGlyphOrder(list(outlines))
    font.setupCharacterMap(names)
    font.setupGlyf(outlines)
    font.setupHorizontalMetrics({name: (width, font.font["glyf"][name].xMin if outlines[name].numberOfContours else 0)
                                 for name, (width, _) in metrics.items()})
    hhea, records = source["hhea"], source["name"]
    font.setupHorizontalHeader(ascent=hhea.ascent, descent=hhea.descent)
    font.setupNameTable({"familyName": "Noto Sans CJK Signs", "styleName": "Regular", "uniqueFontIdentifier": "Noto Sans CJK Signs",
                         "fullName": "Noto Sans CJK Signs", "psName": "NotoSansCJKSigns-Regular", "version": records.getDebugName(5),
                         "copyright": records.getDebugName(0), "licenseDescription": records.getDebugName(13), "licenseInfoURL": records.getDebugName(14)})
    font.setupOS2(sTypoAscender=hhea.ascent, sTypoDescender=hhea.descent, usWinAscent=hhea.ascent, usWinDescent=-hhea.descent)
    font.setupPost()
    font.font["head"].created = font.font["head"].modified = source["head"].modified  # the same file each time
    font.font.recalcTimestamp = False
    out = ROOT / "art/res/dev/apksim/art/fonts/NotoSansCJK-Signs.ttf"
    font.save(out)
    print(f"wrote {out.name}: {len(SIGNS)} signs, {out.stat().st_size} bytes")


if __name__ == "__main__":
    main()
