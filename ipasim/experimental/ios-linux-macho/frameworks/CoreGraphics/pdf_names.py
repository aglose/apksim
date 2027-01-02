#!/usr/bin/env python3
"""Writes CGPDFNames.h: the names of characters (the Adobe Glyph List For New Fonts) and the encodings of ISO 32000-1, annex D, from the tables
of fontTools (pip install fonttools) and Python's own codecs, and the widths of the standard's fourteen fonts, from Adobe's AFM files (which may
be used, copied and distributed for any purpose; matplotlib has them in mpl-data/fonts/pdfcorefonts). Only to be run again to change what is
in it: python3 pdf_names.py FOLDER-OF-THE-AFM-FILES"""
import pathlib
import re
import sys

from fontTools import agl
from fontTools.encodings.MacRoman import MacRoman
from fontTools.encodings.StandardEncoding import StandardEncoding

unicode = {n: u[0] if isinstance(u, tuple) else u for n, u in agl.AGL2UV.items()}
unicode.update({"nbspace": 0xA0, "middot": 0xB7, "sfthyphen": 0xAD, "Tcommaaccent": 0x162, "tcommaaccent": 0x163, "onesuperior": 0xB9, "twosuperior": 0xB2, "threesuperior": 0xB3})
unicode.update({"ff": 0xFB00, "fi": 0xFB01, "fl": 0xFB02, "ffi": 0xFB03, "ffl": 0xFB04, "apple": 0xF8FF})
name_of = {}
for n, u in sorted(unicode.items()):
    if u not in name_of or len(n) < len(name_of[u]):
        name_of[u] = n
for n in [*StandardEncoding, *MacRoman]:
    if n in unicode:
        name_of[unicode[n]] = n
name_of[0xB7] = "periodcentered"


def windows(c):
    if c < 0x20:
        return None
    if c in (0xA0, 0xAD):
        return {0xA0: "space", 0xAD: "hyphen"}[c]
    try:
        return name_of[ord(bytes([c]).decode("cp1252"))]
    except (UnicodeDecodeError, KeyError):
        assert c in (0x7F, 0x81, 0x8D, 0x8F, 0x90, 0x9D), hex(c)
        return "bullet"


def lines(items):
    out, line = [], "   "
    for s in items:
        if len(line) + len(s) > 146:
            out, line = [*out, line], "   "
        line += " " + s
    return "\n".join([*out, line]) + "\n};\n"


def names(what, table):
    return f"static const char *const {what}[256] = {{\n" + lines(f'[{c}] = "{n}",' for c, n in enumerate(table) if n)


def signs(what, table):
    return f"static const uint16_t {what}[256] = {{\n" + lines(f"[{c}] = 0x{ord(u):X}," for c, u in sorted(table.items()))


mac = [None if i < 32 or i == 127 else "space" if n == "nbspace" else n for i, n in enumerate(MacRoman[:256])]
standard = [None if n == ".notdef" else n for n in StandardEncoding]
symbol = dict(zip(range(0x20, 0x41), " !∀#∃%&∋()∗+,−./0123456789:;<=>?≅"))
symbol.update(zip(range(0x41, 0x60), "ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ[∴]⊥_"))
symbol.update(zip(range(0x61, 0x7F), "αβχδεφγηιϕκλμνοπθρστυϖωξψζ{|}∼"))
symbol.update(zip(range(0xA0, 0xF0), "€ϒ′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…⏐⎯↵ℵℑℜ℘⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓◊〈®©™∑⎛⎜⎝⎡⎢⎣⎧⎨⎩⎪"))
symbol.update(zip(range(0xF1, 0xFF), "〉∫⌠⎮⌡⎞⎟⎠⎤⎥⎦⎫⎬⎭"))
dingbats = {0x20: " ", **{c: chr(0x2701 + c - 0x21) for c in range(0x21, 0x7F)}, **{c: chr(0x2761 + c - 0xA1) for c in range(0xA1, 0xA8)}}
dingbats.update({0x25: "☎", 0x2A: "☛", 0x2B: "☞", 0x48: "★", 0x6C: "●", 0x6E: "■", 0x73: "▲", 0x74: "▼", 0x75: "◆", 0x77: "◗"})
dingbats.update(zip(range(0xA8, 0xAC), "♣♦♥♠"))
for i in range(10):
    dingbats.update({0xAC + i: chr(0x2460 + i), 0xB6 + i: chr(0x2776 + i), 0xC0 + i: chr(0x2780 + i), 0xCA + i: chr(0x278A + i)})
dingbats.update(zip(range(0xD4, 0xD8), "➔→↔↕"))
dingbats.update({c: chr(0x2798 + c - 0xD8) for c in range(0xD8, 0xF0)} | {c: chr(0x27B1 + c - 0xF1) for c in range(0xF1, 0xFF)})
signs_named = sorted((n, agl.toUnicode(n, True)) for n in (f"a{i}" for i in range(1, 207)) if agl.toUnicode(n, True))


def metrics(font):
    """The widths of its characters, by code and by name."""
    found = re.findall(r"^C (-?\d+) ; WX (\d+) ; N (\S+) ;", (pathlib.Path(sys.argv[1]) / f"{font}.afm").read_text(), re.M)
    return {int(c): int(w) for c, w, _ in found if int(c) >= 0}, {n: int(w) for _, w, n in found}


fonts = [metrics(f)[1] for f in ("Helvetica", "Helvetica-Bold", "Times-Roman", "Times-Bold", "Times-Italic", "Times-BoldItalic")]
coded = [metrics(f)[0] for f in ("Symbol", "ZapfDingbats")]
widths = ("// The widths of the characters in Helvetica, its bold one, and Times: plain, bold, italic and both. Those of Courier are all 600. Adobe's metrics: Copyright (c) 1985, 1987, 1989, 1990, 1997 Adobe Systems Incorporated.\n"
          "static const struct { const char *name; uint16_t wide[6]; } WIDTHS[] = {\n"
          + lines(f'{{"{n}", {{{", ".join(str(f[n]) for f in fonts)}}}}},' for n in sorted(fonts[0], key=str.encode) if n in unicode)
          + "// And of Symbol and Zapf Dingbats, by their own codes.\nstatic const uint16_t SIGN_WIDTHS[2][256] = {\n"
          + lines("{" + ", ".join(f"[{c}] = {w}" for c, w in sorted(t.items())) + "}," for t in coded))
for table in mac, standard:
    assert all(n in unicode for n in table if n), [n for n in table if n and n not in unicode]
(pathlib.Path(__file__).parent / "CGPDFNames.h").write_text(
    "// Written by pdf_names.py: names of characters, in the order of their bytes, and the encodings of PDF files (ISO 32000-1, annex D).\n"
    "static const struct { const char *name; uint16_t is; } NAMES[] = {\n" + lines(f'{{"{n}", 0x{unicode[n]:X}}},' for n in sorted(unicode, key=str.encode))
    + names("STANDARD", standard) + names("WINDOWS", [windows(c) for c in range(256)]) + names("MACINTOSH", mac)
    + "// The two fonts of the standard that have signs instead of letters.\n" + signs("SYMBOL", symbol) + signs("DINGBATS", dingbats)
    + "static const struct { const char *name; uint16_t is; } DINGBAT_NAMES[] = {\n" + lines(f'{{"{n}", 0x{ord(u):X}}},' for n, u in signs_named) + widths)
