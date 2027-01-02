"""Writes small JBIG2 pictures (ITU-T T.88) for samples.py: just enough of an encoder to have what CGPDFJBIG2.m reads. A picture is a list of rows
of 0 and 1, where 1 is black."""
import re
import pathlib
import struct

SOURCE = (pathlib.Path(__file__).resolve().parents[2] / "frameworks/CoreGraphics/CGPDFJBIG2.m").read_text()
STATES = [(int(a, 16), int(b), int(c), int(d)) for a, b, c, d in re.findall(r"\{(0x[0-9A-F]{4}), (\d+), (\d+), (\d)\}", SOURCE)]  # table E.1
assert len(STATES) == 47


class Coder:
    """Annex E of the standard, the encoder's side."""

    def __init__(self):
        self.a, self.c, self.ct, self.out, self.cx = 0x8000, 0, 12, bytearray(1), {}

    def byte(self):
        if self.out[-1] != 0xFF and self.c >= 0x8000000:
            self.out[-1] += 1
            if self.out[-1] == 0xFF:
                self.c &= 0x7FFFFFF
        elif self.out[-1] != 0xFF:
            self.out.append(self.c >> 19 & 0xFF)
            self.c &= 0x7FFFF
            self.ct = 8
            return
        if self.out[-1] == 0xFF:
            self.out.append(self.c >> 20 & 0xFF)
            self.c &= 0xFFFFF
            self.ct = 7
        else:
            self.out.append(self.c >> 19 & 0xFF)
            self.c &= 0x7FFFF
            self.ct = 8

    def bit(self, name, v):
        i, mps = self.cx.get(name, (0, 0))
        qe, likely, less, turns = STATES[i]
        self.a -= qe
        if v == mps:
            if self.a & 0x8000:
                self.c += qe
                return
            if self.a < qe:
                self.a = qe
            else:
                self.c += qe
            i = likely
        else:
            if self.a < qe:
                self.c += qe
            else:
                self.a = qe
            mps ^= turns
            i = less
        self.cx[name] = i, mps
        while not self.a & 0x8000:
            self.a <<= 1
            self.c <<= 1
            self.ct -= 1
            if not self.ct:
                self.byte()

    def end(self):
        top = self.c + self.a
        self.c |= 0xFFFF
        if self.c >= top:
            self.c -= 0x8000
        for _ in range(2):
            self.c <<= self.ct
            self.byte()
        if self.out[-1] == 0xFF:
            self.out.pop()
        return bytes(self.out[1:]) + b"\xff\xac"

    def integer(self, kind, v):
        """Annex A.2; None is out of band."""
        prev = 1

        def put(b):
            nonlocal prev
            self.bit((kind, prev), b)
            prev = prev << 1 | b if prev < 256 else ((prev << 1 | b) & 511) | 256

        put(int(v is None or v < 0))
        v = abs(v or 0)
        sizes = [(2, 0), (4, 4), (6, 20), (8, 84), (12, 340), (32, 4436)]
        k = max(i for i, (_, low) in enumerate(sizes) if v >= low)
        for i in range(min(k + 1, 5)):
            put(int(i < k))
        for i in reversed(range(sizes[k][0])):
            put(v - sizes[k][1] >> i & 1)

    def id(self, v, length):
        prev = 1
        for i in reversed(range(length)):
            b = v >> i & 1
            self.bit(("id", prev), b)
            prev = prev << 1 | b


def dot(rows, x, y):
    return rows[y][x] if 0 <= y < len(rows) and 0 <= x < len(rows[y]) else 0


# 6.2.5.3: the neighbours from bit 0, with the ones that can move where they are at first
NEAR = [[(-1, 0), (-2, 0), (-3, 0), (-4, 0), (3, -1), (2, -1), (1, -1), (0, -1), (-1, -1), (-2, -1), (-3, -1), (2, -2), (1, -2), (0, -2), (-1, -2), (-2, -2)],
        [(-1, 0), (-2, 0), (-3, 0), (3, -1), (2, -1), (1, -1), (0, -1), (-1, -1), (-2, -1), (2, -2), (1, -2), (0, -2), (-1, -2)],
        [(-1, 0), (-2, 0), (2, -1), (1, -1), (0, -1), (-1, -1), (-2, -1), (1, -2), (0, -2), (-1, -2)],
        [(-1, 0), (-2, 0), (-3, 0), (-4, 0), (2, -1), (1, -1), (0, -1), (-1, -1), (-2, -1), (-3, -1)]]
MOVED = [b"\x03\xff\xfd\xff\x02\xfe\xfe\xfe", b"\x03\xff", b"\x02\xff", b"\x02\xff"]


def generic(coder, rows, template, typical=False):
    was = False
    for y, row in enumerate(rows):
        if typical:
            same = row == (rows[y - 1] if y else [0] * len(row))
            coder.bit(("dot", [0x9B25, 0x0795, 0x00E5, 0x0195][template]), int(same != was))
            was = same
            if same:
                continue
        for x, v in enumerate(row):
            coder.bit(("dot", sum(dot(rows, x + i, y + j) << k for k, (i, j) in enumerate(NEAR[template]))), v)


def refine(coder, rows, old, template):
    near = [[(1, -1, 0), (1, 1, -1), (1, 0, -1), (1, -1, -1), (0, 1, 1), (0, 0, 1), (0, -1, 1), (0, 1, 0), (0, 0, 0), (0, -1, 0), (0, 1, -1), (0, 0, -1), (0, -1, -1)],
            [(1, -1, 0), (1, 1, -1), (1, 0, -1), (1, -1, -1), (0, 1, 1), (0, 0, 1), (0, 1, 0), (0, 0, 0), (0, -1, 0), (0, 0, -1)]][template]
    for y, row in enumerate(rows):
        for x, v in enumerate(row):
            coder.bit(("old", sum(dot(rows if new else old, x + i, y + j) << k for k, (new, i, j) in enumerate(near))), v)


def segment(number, kind, others, data, page=1):
    return struct.pack(">IBB", number, kind, len(others) << 5) + bytes(others) + struct.pack(">BI", page, len(data)) + data


def region(rows, x=0, y=0, how=0):
    return struct.pack(">IIIIB", len(rows[0]), len(rows), x, y, how)


def page(w, h):
    return segment(0, 48, [], struct.pack(">IIIIBH", w, h, 0, 0, 0, 0))


def plain(rows, template, typical):
    c = Coder()
    generic(c, rows, template, typical)
    return page(len(rows[0]), len(rows)) + segment(1, 38, [], region(rows) + bytes([template << 1 | typical << 3]) + MOVED[template] + c.end())


def by_fax(rows, coded):
    return page(len(rows[0]), len(rows)) + segment(1, 38, [], region(rows) + b"\x01" + coded)


def refined(rows, template):
    """A wrong picture that only others use, and what is right by it."""
    old = [[v ^ (x == y) for x, v in enumerate(row)] for y, row in enumerate(rows)]
    a, b = Coder(), Coder()
    generic(a, old, 0)
    refine(b, rows, old, template)
    return (page(len(rows[0]), len(rows)) + segment(1, 36, [], region(rows) + b"\x00" + MOVED[0] + a.end())
            + segment(2, 42, [1], region(rows) + (b"\x01" if template else b"\x00\xff\xff\xff\xff") + b.end()))


def letters(rows, side):
    """What all pages share, a dictionary with each different square of the picture, and a page of them in their places."""
    squares, places = [], []
    for y in range(0, len(rows), side):
        for x in range(0, len(rows[0]), side):
            s = [row[x:x + side] for row in rows[y:y + side]]
            if s not in squares:
                squares.append(s)
            places.append((y // side, x, squares.index(s)))
    c = Coder()
    c.integer("dh", side)
    for i, s in enumerate(squares):
        c.integer("dw", 0 if i else side)
        generic(c, s, 0)
    c.integer("dw", None)
    c.integer("ex", 0)
    c.integer("ex", len(squares))
    shared = segment(0, 0, [], struct.pack(">H", 0) + MOVED[0] + struct.pack(">II", len(squares), len(squares)) + c.end(), 0)
    c, length = Coder(), max((len(squares) - 1).bit_length(), 0)
    c.integer("dt", 0)
    for row in range(len(rows) // side):
        c.integer("dt", side if row else 0)
        end = None
        for k, (_, x, which) in enumerate(p for p in places if p[0] == row):
            c.integer("ds" if k else "fs", 1 if k else 0)
            c.id(which, length)
        c.integer("ds", None)
    text = segment(2, 6, [0], region(rows) + struct.pack(">HI", 1 << 4, len(places)) + c.end())
    return shared, page(len(rows[0]), len(rows)).replace(b"\0\0\0\0", b"\0\0\0\1", 1) + text


def halftone(rows, side):
    """The same squares as patterns on a grid."""
    squares, grid = [], []
    for y in range(0, len(rows), side):
        grid.append([])
        for x in range(0, len(rows[0]), side):
            s = [row[x:x + side] for row in rows[y:y + side]]
            if s not in squares:
                squares.append(s)
            grid[-1].append(squares.index(s))
    c = Coder()
    wide = [sum((s[y] for s in squares), []) for y in range(side)]
    saved = NEAR[0][4]
    NEAR[0][4] = (-side, 0)  # 6.7.5: where the first that can move is here
    generic(c, wide, 0)
    NEAR[0][4] = saved
    patterns = segment(1, 16, [], struct.pack(">BBBI", 0, side, side, len(squares) - 1) + c.end())
    c = Coder()
    planes = (len(squares) - 1).bit_length()
    gray = [[v ^ v >> 1 for v in row] for row in grid]
    for p in reversed(range(planes)):
        generic(c, [[v >> p & 1 for v in row] for row in gray], 0)
    data = region(rows) + struct.pack(">BIIiiHH", 0, len(grid[0]), len(grid), 0, 0, side << 8, 0) + c.end()
    return page(len(rows[0]), len(rows)) + patterns + segment(2, 22, [1], data)
