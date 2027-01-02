"""Boxes.ttf, a variable font (OpenType) made here: its one letter, A, is a box, 500 units wide and at the end of the axis "wdth" 800."""
import struct


def table_of(font):
    pad = lambda b: b + b"\0" * (-len(b) % 4)
    total = lambda b: sum(struct.unpack(f">{len(pad(b)) // 4}I", pad(b))) & 0xFFFFFFFF
    at, records, body = 12 + 16 * len(font), b"", b""
    for tag in sorted(font):
        records += tag.encode() + struct.pack(">III", total(font[tag]), at + len(body), len(font[tag]))
        body += pad(font[tag])
    return struct.pack(">IHHHH", 0x00010000, len(font), 128, 3, len(font) * 16 - 128) + records + body


def boxes():
    # .notdef has no outline; A is (0,0) (0,700) (500,700) (500,0), all on the curve and written as words.
    box = struct.pack(">hhhhh", 1, 0, 0, 500, 700) + struct.pack(">HH", 3, 0) + b"\x01" * 4 + struct.pack(">4h", 0, 0, 500, 0) + struct.pack(">4h", 0, 700, 0, -700)
    box += b"\0" * (-len(box) % 2)
    names = {1: "Boxes", 2: "Regular", 4: "Boxes Regular", 6: "Boxes-Regular", 256: "Width"}
    strings, entries = b"", b""
    for i, text in sorted(names.items()):
        entries += struct.pack(">6H", 3, 1, 0x409, i, len(text) * 2, len(strings))
        strings += text.encode("utf-16-be")
    # At the end of the axis the right side and the advance (the second phantom point) are 300 further to the right.
    deltas = bytes([0, 0x47]) + struct.pack(">8h", 0, 0, 300, 300, 0, 300, 0, 0) + b"\x87"
    moves = struct.pack(">HHHHh", 1, 10, len(deltas), 0xA000, 0x4000) + deltas
    moves += b"\0" * (len(moves) % 2)
    segments = struct.pack(">9H2h2H", 4, 4, 1, 0, 65, 0xFFFF, 0, 65, 0xFFFF, 1 - 65, 1, 0, 0)
    return table_of({
        "head": struct.pack(">IIIIHHqqhhhhHHhhh", 0x10000, 0x10000, 0, 0x5F0F3CF5, 0, 1000, 0, 0, 0, 0, 500, 700, 0, 8, 2, 0, 0),
        "hhea": struct.pack(">IhhhHhhhhhhhhhhhH", 0x10000, 800, -200, 0, 500, 0, 0, 500, 1, 0, 0, 0, 0, 0, 0, 0, 2),
        "maxp": struct.pack(">I14H", 0x10000, 2, 4, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0),
        "OS/2": struct.pack(">HhHHH11h10sIIII4sHHHhhhHHIIhhHHH", 4, 500, 400, 5, 0, *[0] * 11, b"\0" * 10, 1, 0, 0, 0, b"none", 64, 65, 65, 800, -200, 0, 800, 200, 1, 0,
                            500, 700, 0, 32, 1),
        "hmtx": struct.pack(">HhHh", 500, 0, 500, 0),
        "cmap": struct.pack(">HHHHIHHH", 0, 1, 3, 1, 12, 4, 6 + len(segments), 0) + segments,
        "loca": struct.pack(">3H", 0, 0, len(box) // 2),
        "glyf": box,
        "name": struct.pack(">HHH", 0, len(names), 6 + len(entries)) + entries + strings,
        "post": struct.pack(">IIhhIIIII", 0x30000, 0, -100, 50, 0, 0, 0, 0, 0),
        "fvar": struct.pack(">IHHHHHH", 0x10000, 16, 2, 1, 20, 0, 8) + b"wdth" + struct.pack(">iiiHH", 100 << 16, 100 << 16, 200 << 16, 0, 256),
        "gvar": struct.pack(">IHHIHHI", 0x10000, 1, 0, 26, 2, 0, 26) + struct.pack(">3H", 0, 0, len(moves) // 2) + moves,
    })


def build(app, n, car):
    (app / "Boxes.ttf").write_bytes(boxes())
