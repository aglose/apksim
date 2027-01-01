#!/usr/bin/env python3
"""Makes the files in Resources/: one document of two pages, and the same once more as other programs would write or protect it.
codecs.pdf has one picture by each way that a file can hold pictures and streams. Needs qpdf, brotli and Pillow with libtiff and OpenJPEG, and is run by hand: python3 apps/CheckPDF/samples.py. The app compares each with the first."""
import base64
import io
import pathlib
import re
import subprocess
import tempfile
import zlib

import brotli
from PIL import Image

import jbig2

HERE = pathlib.Path(__file__).resolve().parent / "Resources"
PAGE = b"""
1 0 0 rg 10 160 30 30 re f
0 1 0 0 k 50 160 30 30 re f
/Lab cs 60 -60 40 sc 90 160 30 30 re f
/Spot cs 0.5 scn 130 160 30 30 re f
% a square with a square hole
0 0 1 rg 10 120 30 30 re 20 130 10 10 re f*
q 50 120 30 30 re W n /Axial sh Q
q 90 120 30 30 re W n /Radial sh Q
/Pattern cs /Tiles scn 130 120 32 32 re f
/Bare cs 1 0 1 /Plain scn 170 120 24 24 re f
q 0 g 10 80 30 30 re f /Half gs 1 0 0 rg 10 80 30 30 re f Q
q 1 0 0 1 50 80 cm /Turned Do Q
q /Masked gs 0 0 1 rg 90 80 30 30 re f Q
/OC /Hidden BDC 0 g 130 80 30 30 re f EMC
q 30 0 0 30 170 80 cm
BI /W 2 /H 2 /BPC 8 /CS /RGB /F /AHx ID
FF0000 00FF00 0000FF FFFF00>
EI Q
q 30 0 0 30 10 40 cm /Few Do Q
q 30 0 0 30 50 40 cm /Keyed Do Q
q 30 0 0 30 90 40 cm /Soft Do Q
q 0 0.5 0 rg 30 0 0 30 130 40 cm /Stencil Do Q
q 30 0 0 30 165 40 cm /Fax Do Q
BT /Square 10 Tf 1 0 0 rg 10 10 Td (ab) Tj 20 0 Td 15 Tw ( a) Tj ET
q BT /Text 60 Tf 7 Tr 76 -10 Td (l) Tj ET 0 0 1 rg 70 5 30 30 re f Q
0 g BT /Text 12 Tf 110 12 Td [(Hel) -500 (lo \\351)] TJ ET
q 4 w 0 G [8 4] 0 d 10 155 m 60 155 l S Q
"""
SECOND = b"0 0.5 0 rg 100 100 50 100 re f\n"


def stream(entries, data, pack=True):
    if pack:
        data, entries = zlib.compress(data), entries + " /Filter /FlateDecode"
    return b"<< %s /Length %d >>\nstream\n%s\nendstream" % (entries.encode(), len(data), data)


def fax(image):
    """Its rows by CCITT's group 4, as libtiff writes them."""
    out = io.BytesIO()
    image.point(lambda v: not v).save(out, "TIFF", compression="group4")
    tiff = Image.open(io.BytesIO(out.getvalue()))
    at, size = tiff.tag_v2[273], tiff.tag_v2[279]
    assert len(at) == 1 and tiff.tag_v2[262] == 1  # so a 1 is coded as black, which is what was turned above
    return out.getvalue()[at[0]:at[0] + size[0]]


def document():
    circle = Image.new("1", (64, 64), 1)
    for y in range(64):
        for x in range(64):
            if (x - 32) ** 2 + (y - 32) ** 2 < 24 ** 2:
                circle.putpixel((x, y), 0)
    box = "/BBox [0 0 %d %d]"
    objects = {
        1: b"<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [30 0 R] /D << /OFF [30 0 R] >> >> /Lang (en) >>",
        2: b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 200 200] >>",
        3: b"<< /Type /Page /Parent 2 0 R /Contents [5 0 R 6 0 R] /Resources 7 0 R /TrimBox [5 5 195 195] >>",
        4: b"<< /Type /Page /Parent 2 0 R /Contents 8 0 R /MediaBox [0 0 200 300] /CropBox [50 50 150 250] /Rotate 90 /Resources << >> /Test << /Yes true /Whole 7 /Part 2.5 /Name /A#20B "
           b"/Text (a\\(b\\)\\101) /Wide <FEFF00E90021> /List [1 2.5 null (x)] /When (D:20240229123045+01'30') >> >>",
        5: stream("", PAGE[:PAGE.index(b"q 50")]), 6: stream("", PAGE[PAGE.index(b"q 50"):]),
        7: b"""<< /ColorSpace << /Lab [/Lab << /WhitePoint [0.9505 1 1.089] /Range [-100 100 -100 100] >>] /Spot [/Separation /Teal /DeviceRGB 10 0 R] /Bare [/Pattern /DeviceRGB] >>
/Shading << /Axial << /ShadingType 2 /ColorSpace /DeviceRGB /Coords [50 0 80 0] /Function 11 0 R >>
/Radial << /ShadingType 3 /ColorSpace /DeviceGray /Coords [105 135 0 105 135 15] /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >> /Extend [true true] >> >>
/Pattern << /Tiles 12 0 R /Plain 13 0 R >>
/ExtGState << /Half << /ca 0.5 >> /Masked << /SMask << /S /Luminosity /G 14 0 R >> >> >>
/XObject << /Turned 15 0 R /Few 16 0 R /Keyed 17 0 R /Soft 18 0 R /Stencil 20 0 R /Fax 21 0 R >>
/Font << /Square 22 0 R /Text << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> /Properties << /Hidden 30 0 R >> >>""",
        8: stream("", SECOND),
        10: stream("/FunctionType 4 /Domain [0 1] /Range [0 1 0 1 0 1]", b"{ dup 0.4 gt { pop 0 0.5 0.5 } { 1 exch dup } ifelse }"),
        11: b"<< /FunctionType 3 /Domain [0 1] /Bounds [0.5] /Encode [0 1 0 1] /Functions [ << /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 1 0] /N 1 >> 19 0 R ] >>",
        12: stream("/PatternType 1 /PaintType 1 /TilingType 1 /XStep 8 /YStep 8 /Matrix [1 0 0 1 130 120] /Resources << >> " + box % (8, 8), b"1 0.5 0 rg 0 0 4 4 re f 0 0.5 1 rg 4 4 4 4 re f"),
        13: stream("/PatternType 1 /PaintType 2 /TilingType 1 /XStep 6 /YStep 6 /Matrix [2 0 0 2 170 120] /Resources << >> " + box % (6, 6), b"0 0 3 6 re f"),
        14: stream("/Type /XObject /Subtype /Form /Group << /S /Transparency /CS /DeviceGray >> " + box % (200, 200), b"1 g 90 80 15 30 re f 0.5 g 105 80 15 30 re f"),
        15: stream("/Type /XObject /Subtype /Form /Matrix [0 1 -1 0 30 0] " + box % (30, 20), b"0 1 1 rg 0 0 100 100 re f 0 g 0 0 10 10 re f"),
        16: stream("/Type /XObject /Subtype /Image /Width 4 /Height 1 /BitsPerComponent 2 /ColorSpace [/Indexed /DeviceRGB 3 <FF0000 00FF00 0000FF 000000>]", b"\x1b"),
        17: stream("/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Mask [10 20]", b"\x0f\x80"),
        18: stream("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceCMYK /SMask 23 0 R", b"\xff\x00\x00\x00"),
        19: stream("/FunctionType 0 /Domain [0 1] /Range [0 1 0 1 0 1] /Size [2] /BitsPerSample 8", b"\x00\xff\x00\x00\x00\xff"),
        20: stream("/Type /XObject /Subtype /Image /ImageMask true /Width 8 /Height 2 /BitsPerComponent 1", b"\x0f\xf0"),
        21: stream("/Type /XObject /Subtype /Image /Width 64 /Height 64 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 64 /Rows 64 >>", fax(circle), False),
        22: b"<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] /FontMatrix [0.001 0 0 0.001 0 0] /CharProcs << /square 24 0 R /low 25 0 R >> "
            b"/Encoding << /Type /Encoding /Differences [97 /square /low] >> /FirstChar 97 /LastChar 98 /Widths [1000 1000] /Resources << >> >>",
        23: stream("/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray", b"\xff\x00"),
        24: stream("", b"1000 0 0 0 1000 1000 d1 0 0 1000 1000 re f"),
        25: stream("", b"1000 0 0 0 1000 1000 d1 0 0 1000 500 re f"),
        30: b"<< /Type /OCG /Name (Hidden) >>",
        31: b"<< /Title (Samples) /Author <FEFF00C9> >>",
    }
    return assembled(objects)


def assembled(objects):
    out, places = b"%PDF-1.5\n%\xe2\xe3\xcf\xd3\n", {}
    for n, body in objects.items():
        places[n] = len(out)
        out += b"%d 0 obj\n%s\nendobj\n" % (n, body)
    end = max(places) + 1
    table = b"".join(b"%010d 00000 n \n" % places[n] if n in places else b"0000000000 65535 f \n" for n in range(end))
    return out + b"xref\n0 %d\n%strailer\n<< /Size %d /Root 1 0 R %s/ID [<00112233445566778899AABBCCDDEEFF> <00112233445566778899AABBCCDDEEFF>] >>\nstartxref\n%d\n%%%%EOF\n" % (end, table, end, b"/Info 31 0 R " if 31 in objects else b"", len(out))


def lzw(data):
    """Without a table: each byte as it is, and the table emptied before the codes become longer."""
    bits = ""
    for i in range(0, len(data), 200):
        bits += format(256, "09b") + "".join(format(b, "09b") for b in data[i:i + 200])
    bits += format(257, "09b")
    return int(bits.ljust(-(-len(bits) // 8) * 8, "0"), 2).to_bytes(-(-len(bits) // 8), "big")


def saved(image, kind, **how):
    out = io.BytesIO()
    image.save(out, kind, **how)
    return out.getvalue()


CODECS = ["raw", "fax", "fax3", "jbig2 0", "jbig2 1", "jbig2 2", "jbig2 3", "jbig2 fax", "jbig2 refined 0", "jbig2 refined 1", "jbig2 letters", "jbig2 halftone",
          "raw gray", "jpx gray", "jpx stream", "jpx indexed", "dct gray", "lzw", "run", "hex", "85", "brotli", "png up", "tiff predictor",
          "raw rgb", "jpx rgb", "jpx alpha", "dct rgb", "dct cmyk", "16 bits", "matte"]


def codecs():
    """Each at its number's place, six in a row from the top left, 32 points a side; those of a kind have one picture."""
    dots = [[int((x // 8 + y // 16) % 3 == 0 or (x - 40) ** 2 + (y - 20) ** 2 < 150) for x in range(64)] for y in range(64)]
    bilevel = Image.new("1", (64, 64))
    bilevel.putdata([255 * (1 - v) for row in dots for v in row])
    gray = Image.new("L", (32, 32))
    gray.putdata([min(x // 8 * 40 + y // 8 * 45, 255) for y in range(32) for x in range(32)])
    rgb = Image.merge("RGB", [gray, gray.transpose(Image.Transpose.FLIP_LEFT_RIGHT), gray.transpose(Image.Transpose.FLIP_TOP_BOTTOM)])
    g, c = gray.tobytes(), rgb.tobytes()
    shared, page = jbig2.letters(dots, 8)
    two = "/Width 64 /Height 64 /BitsPerComponent 1 /ColorSpace /DeviceGray"
    one, three = ("/Width 32 /Height 32 /BitsPerComponent 8 /ColorSpace " + s for s in ("/DeviceGray", "/DeviceRGB"))
    fax3 = saved(bilevel.point(lambda v: not v), "TIFF", compression="group3")
    tiff = Image.open(io.BytesIO(fax3)).tag_v2
    cmyk = Image.merge("CMYK", [b.point(lambda v: 255 - v) for b in rgb.split()] + [Image.new("L", (32, 32))])
    ups = b"".join(b"\x02" + bytes((g[y * 32 + x] - (g[y * 32 - 32 + x] if y else 0)) & 255 for x in range(32)) for y in range(32))
    lefts = b"".join(bytes((g[y * 32 + x] - (g[y * 32 + x - 1] if x else 0)) & 255 for x in range(32)) for y in range(32))
    few = Image.new("L", (32, 32))
    few.putdata([y // 8 * 4 + x // 8 for y in range(32) for x in range(32)])
    table = "".join("%02X" % min(x * 40 + y * 45, 255) * 3 for y in range(4) for x in range(4))
    half = Image.new("L", (32, 32), 128)
    mixed = bytes((v + m) // 2 for v, m in zip(c, (255, 0, 0) * 1024))
    images = {
        "raw": (two, bilevel.tobytes()), "fax": (two + " /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 64 /Rows 64 >>", fax(bilevel)),
        "fax3": (two + " /Filter /CCITTFaxDecode /DecodeParms << /K 0 /Columns 64 /Rows 64 >>", fax3[tiff[273][0]:tiff[273][0] + tiff[279][0]]),
        **{f"jbig2 {t}": (two + " /Filter /JBIG2Decode", jbig2.plain(dots, t, t % 2 == 0)) for t in range(4)},
        "jbig2 fax": (two + " /Filter /JBIG2Decode", jbig2.by_fax(dots, fax(bilevel))),
        **{f"jbig2 refined {t}": (two + " /Filter /JBIG2Decode", jbig2.refined(dots, t)) for t in range(2)},
        "jbig2 letters": (two + " /Filter /JBIG2Decode /DecodeParms << /JBIG2Globals 5 0 R >>", page),
        "jbig2 halftone": (two + " /Filter /JBIG2Decode", jbig2.halftone(dots, 8)),
        "raw gray": (one, g), "jpx gray": ("/Width 32 /Height 32 /Filter /JPXDecode", saved(gray, "JPEG2000")),
        "jpx stream": (one + " /Filter /JPXDecode", saved(gray, "JPEG2000", no_jp2=True)),
        "jpx indexed": (f"/Width 32 /Height 32 /Filter /JPXDecode /ColorSpace [/Indexed /DeviceRGB 15 <{table}>]", saved(few, "JPEG2000")),
        "dct gray": (one + " /Filter /DCTDecode", saved(gray, "JPEG", quality=100)), "lzw": (one + " /Filter /LZWDecode", lzw(g)),
        "run": (one + " /Filter /RunLengthDecode", b"".join(bytes([249, g[i]]) for i in range(0, 1024, 8)) + b"\x80"),
        "hex": (one + " /Filter [/AHx]", g.hex().encode() + b">"), "85": (one + " /Filter [/A85 /Fl]", base64.a85encode(zlib.compress(g)) + b"~>"),
        "brotli": (one + " /Filter /BrotliDecode", brotli.compress(g)),
        "png up": (one + " /Filter /FlateDecode /DecodeParms << /Predictor 12 /Columns 32 >>", zlib.compress(ups)),
        "tiff predictor": (one + " /Filter /FlateDecode /DecodeParms << /Predictor 2 /Columns 32 >>", zlib.compress(lefts)),
        "raw rgb": (three, c), "jpx rgb": ("/Width 32 /Height 32 /Filter /JPXDecode", saved(rgb, "JPEG2000")),
        "jpx alpha": ("/Width 32 /Height 32 /SMaskInData 1 /Filter /JPXDecode", saved(Image.merge("RGBA", [*rgb.split(), half]), "JPEG2000")),
        "dct rgb": (three + " /Filter /DCTDecode", saved(rgb, "JPEG", quality=100, subsampling=0)),
        "dct cmyk": ("/Width 32 /Height 32 /BitsPerComponent 8 /ColorSpace /DeviceCMYK /Filter /DCTDecode /Decode [1 0 1 0 1 0 1 0]", saved(cmyk, "JPEG", quality=100, subsampling=0)),
        "16 bits": (three.replace("8 /C", "16 /C"), b"".join(bytes([v, v]) for v in c)), "matte": (three + " /SMask 6 0 R", mixed)}
    assert list(images) == CODECS
    draw = "".join("q 32 0 0 32 %d %d cm /I%d Do Q\n" % (4 + i % 6 * 36, 184 - i // 6 * 36, i) for i in range(len(images)))
    objects = {1: b"<< /Type /Catalog /Pages 2 0 R >>", 2: b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
               3: b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 220 220] /Contents 4 0 R /Resources << /XObject << %s >> >> >>" % " ".join("/I%d %d 0 R" % (i, i + 10) for i in range(len(images))).encode(),
               4: stream("", draw.encode()), 5: stream("", shared, False), 6: stream("/Type /XObject /Subtype /Image /Matte [1 0 0] " + one, half.tobytes())}
    objects.update({i + 10: stream("/Type /XObject /Subtype /Image " + how, data, False) for i, (how, data) in enumerate(images.values())})
    return assembled(objects)


def main():
    HERE.mkdir(exist_ok=True)
    plain = document()
    (HERE / "plain.pdf").write_bytes(plain)
    (HERE / "codecs.pdf").write_bytes(codecs())
    # Every place in the table is wrong and the end is missing, as after a download that broke off
    (HERE / "damaged.pdf").write_bytes(re.sub(rb"(\d{10}) 00000 n", b"0000000007 00000 n", plain)[:-60])
    with tempfile.TemporaryDirectory() as t:
        for name, *how in [("streams", "--object-streams=generate"), ("rc4-40", "--allow-weak-crypto", "--encrypt", "user", "owner", "40", "--"),
                           ("rc4-128", "--allow-weak-crypto", "--encrypt", "", "owner", "128", "--use-aes=n", "--print=none", "--"),
                           ("aes-128", "--allow-weak-crypto", "--encrypt", "user", "owner", "128", "--use-aes=y", "--"),
                           ("aes-256", "--encrypt", "user", "owner", "256", "--extract=n", "--"), ("linear", "--linearize")]:
            subprocess.run(["qpdf", "--static-id", "--static-aes-iv", HERE / "plain.pdf", *how, f"{t}/x.pdf"], check=True)
            (HERE / f"{name}.pdf").write_bytes(pathlib.Path(t, "x.pdf").read_bytes())


main()
