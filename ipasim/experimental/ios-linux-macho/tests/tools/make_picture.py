#!/usr/bin/env python3
"""Writes GIF, PNG and APNG files, whole ones and ones that no encoder writes, and says what they show.
For tests/resources.py.

A picture's rows are lists of indexes (GIF, and PNG of kind 3) or of tuples of samples (PNG). A frame is a dict; the
keys that are not given: x, y = 0, delay = 0, dispose = 0, and w, h from its rows. gif_shows() and apng_shows() compose
the frames as the two formats say, in premultiplied BGRA, without looking at the decoder.
"""

import struct
import zlib

CLEAR = (0, 0, 0, 0)


# ---- GIF ----
def lzw(indexes, least, clears=True, stop=True):
    """The codes as bytes. clears=False: when the table is full it is kept, as some encoders do."""
    out, bits, count = bytearray(), 0, 0
    clear, size = 1 << least, least + 1

    def give(code):
        nonlocal bits, count
        bits |= code << count
        count += size
        while count >= 8:
            out.append(bits & 255)
            bits >>= 8
            count -= 8

    table, after = {(i,): i for i in range(clear)}, clear + 2
    give(clear)
    old = ()
    for i in indexes:
        if old + (i,) in table:
            old += (i,)
            continue
        give(table[old])
        if after < 4096:
            if after == 1 << size:
                size += 1
            table[old + (i,)] = after
            after += 1
        elif clears:
            give(clear)
            table, after, size = {(i,): i for i in range(clear)}, clear + 2, least + 1
        old = (i,)
    if old:
        give(table[old])
        if after == 1 << size and size < 12:
            size += 1
    if stop:
        give(clear + 1)
    if count:
        out.append(bits & 255)
    return bytes(out)


def codes(values, size):
    """Codes of one size, for streams that lzw() would not write."""
    n = sum(v << i * size for i, v in enumerate(values))
    return n.to_bytes((len(values) * size + 7) // 8, "little")


def flood(n):
    """Codes that a table of 256 colours turns into n x 3839 pixels of colour 0, twelve bits for each 3839."""
    bits, count, size = 256 | 0 << 9, 18, 9
    for code in range(258, 4096):  # each is the one before and one more pixel
        bits |= code << count
        count += size
        size += code + 1 == 1 << size and size < 12
    bits |= 4095 << count & (1 << (count + 7) // 8 * 8) - 1
    return bits.to_bytes((count + 7) // 8, "little") + b"\xff" * (3 * n // 2)


def blocks(data, most=255):
    return b"".join(bytes([len(data[i : i + most])]) + data[i : i + most] for i in range(0, len(data), most)) + b"\0"


def table(colours):
    least = max(1, (len(colours) - 1).bit_length())
    return least, b"".join(bytes(c[:3]) for c in colours) + bytes(3 * ((1 << least) - len(colours)))


def gif_frame(rows, colours=None, least=None, data=None, clears=True, most=255, interlaced=False, **f):
    """A graphic control extension and an image. colours: a table of its own. data: instead of the compressed rows."""
    h, w = f.get("h", len(rows)), f.get("w", len(rows[0]) if rows else 0)
    own, flags = b"", 0x40 if interlaced else 0
    if colours:
        n, own = table(colours)
        flags |= 0x80 | n - 1
        least = least or max(2, n)
    least = least or 8
    if data is None:
        order = [y for a, b in ((0, 8), (4, 8), (2, 4), (1, 2)) for y in range(a, h, b)] if interlaced else range(h)
        data = lzw([i for y in order if y < len(rows) for i in rows[y]], least, clears)
    clear = f.get("clear")
    out = (
        b"\x21\xf9\x04"
        + struct.pack("<BHB", f.get("dispose", 0) << 2 | (clear is not None), f.get("delay", 0), clear or 0)
        + b"\0"
    )
    return (
        out
        + b"\x2c"
        + struct.pack("<4HB", f.get("x", 0), f.get("y", 0), w, h, flags)
        + own
        + bytes([least])
        + blocks(data, most)
    )


def gif(w, h, frames, colours=None, loops=None, end=b"\x3b"):
    """frames: bytes from gif_frame(), or its arguments as a dict."""
    n, all = table(colours) if colours else (0, b"")
    out = b"GIF89a" + struct.pack("<HHBBB", w, h, 0x80 | n - 1 if colours else 0, 0, 0) + all
    if loops is not None:
        out += b"\x21\xff\x0bNETSCAPE2.0\x03\x01" + struct.pack("<H", loops) + b"\0"
    return out + b"".join(f if isinstance(f, bytes) else gif_frame(**f) for f in frames) + end


def gif_shows(w, h, frames, colours=None):
    canvas, out = [[CLEAR] * w for _ in range(h)], []
    for f in frames:
        before = [row[:] for row in canvas]
        x0, y0, have = f.get("x", 0), f.get("y", 0), f.get("colours") or colours
        at = [
            (x0 + x, y0 + y, i)
            for y, row in enumerate(f["rows"])
            for x, i in enumerate(row)
            if x0 + x < w and y0 + y < h
        ]
        for x, y, i in at:
            if i != f.get("clear"):
                canvas[y][x] = (*have[i][:3], 255)
        out.append(bgra(canvas))
        if f.get("dispose") == 2:
            for x, y, _ in at:
                canvas[y][x] = CLEAR
        elif f.get("dispose") == 3:
            canvas = before
    return b"".join(out)


def bgra(canvas):
    """Premultiplied (r, g, b, a) as the bytes of little-endian ARGB."""
    return b"".join(bytes((b, g, r, a)) for row in canvas for r, g, b, a in row)


# ---- PNG ----
CHANNELS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
PASSES = ((0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2))
SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(name, body=b"", length=None):
    return (
        struct.pack(">I", len(body) if length is None else length)
        + name
        + body
        + struct.pack(">I", zlib.crc32(name + body))
    )


def ihdr(w, h, depth=8, kind=6, interlaced=False):
    return chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, kind, 0, 0, interlaced))


def filtered(row, up, step, how):
    out = bytearray([how])
    for i, v in enumerate(row):
        a, b, c = row[i - step] if i >= step else 0, up[i], up[i - step] if i >= step else 0
        p = a + b - c
        paeth = min((abs(p - a), 0, a), (abs(p - b), 1, b), (abs(p - c), 2, c))[2]
        out.append(v - (0, a, b, (a + b) // 2, paeth)[how] & 255)
    return bytes(out)


def raw(rows, depth=8, kind=6, interlaced=False):
    """The rows before they are compressed, with every kind of filter."""
    h, w, n, out = len(rows), len(rows[0]), CHANNELS[kind], b""
    step = max(1, n * depth // 8)
    for x0, y0, dx, dy in PASSES if interlaced else ((0, 0, 1, 1),):
        if x0 >= w or y0 >= h:
            continue
        up = bytes((len(range(x0, w, dx)) * n * depth + 7) // 8)
        for k, y in enumerate(range(y0, h, dy)):
            bits = "".join(f"{v:0{depth}b}" for x in range(x0, w, dx) for v in (rows[y][x] if n > 1 else (rows[y][x],)))
            row = int(bits.ljust((len(bits) + 7) // 8 * 8, "0"), 2).to_bytes(len(up), "big")
            out += filtered(row, up, step, k % 5)
            up = row
    return out


def png(rows, depth=8, kind=6, interlaced=False, colours=None, clear=None, pieces=1):
    """colours: (r, g, b, a) for kind 3. clear: the samples that are transparent. pieces: IDAT chunks."""
    out = SIGNATURE + ihdr(len(rows[0]), len(rows), depth, kind, interlaced) + extras(colours, clear)
    data = zlib.compress(raw(rows, depth, kind, interlaced))
    n = -(-len(data) // pieces)
    return out + b"".join(chunk(b"IDAT", data[i : i + n]) for i in range(0, len(data), n)) + chunk(b"IEND")


def crushed(rows, kind=6, interlaced=False):
    """An RGBA picture as Xcode puts it into an app: a chunk of its own comes first, the data has no zlib header, and
    the pixels are premultiplied with blue first."""
    rows = [[(b, g, r, a)[: CHANNELS[kind]] for r, g, b, a in map(premultiplied, row)] for row in rows]
    pack = zlib.compressobj(9, zlib.DEFLATED, -15)
    data = pack.compress(raw(rows, 8, kind, interlaced)) + pack.flush()
    head = SIGNATURE + chunk(b"CgBI", b"P\0 \6") + ihdr(len(rows[0]), len(rows), 8, kind, interlaced)
    return head + chunk(b"IDAT", data[:99]) + chunk(b"IDAT", data[99:]) + chunk(b"IEND")


def extras(colours, clear):
    if colours:
        return chunk(b"PLTE", b"".join(bytes(c[:3]) for c in colours)) + chunk(b"tRNS", bytes(c[3] for c in colours))
    return chunk(b"tRNS", struct.pack(f">{len(clear)}H", *clear)) if clear else b""


def fctl(number, w, h, x=0, y=0, delay=0, dispose=0, blend=0, under=1000):
    return chunk(b"fcTL", struct.pack(">5IHHBB", number, w, h, x, y, delay, under, dispose, blend))


def apng(w, h, frames, loops=0, hidden=None, count=None, end=chunk(b"IEND")):
    """frames: dicts with rows (RGBA), x, y, delay (ms), dispose, blend.
    hidden: rows of a picture that is not in the animation."""
    out, number = (
        SIGNATURE + ihdr(w, h) + chunk(b"acTL", struct.pack(">II", len(frames) if count is None else count, loops)),
        0,
    )
    if hidden:
        out += chunk(b"IDAT", zlib.compress(raw(hidden)))
    for i, f in enumerate(frames):
        rows, data = f["rows"], zlib.compress(raw(f["rows"]))
        out += fctl(number, len(rows[0]), len(rows), **{k: v for k, v in f.items() if k != "rows"})
        number += 1
        if i or hidden:
            out += chunk(b"fdAT", struct.pack(">I", number) + data)
            number += 1
        else:
            out += chunk(b"IDAT", data)
    return out + end


def premultiplied(p):
    return (*((v * p[3] + 127) // 255 for v in p[:3]), p[3])


def png_shows(rows, depth=8, kind=6, colours=None, clear=None):
    top, out = (1 << depth) - 1, []
    for row in rows:
        line = []
        for v in row:
            v = v if isinstance(v, tuple) else (v,)
            if kind == 3:
                line.append(premultiplied(colours[v[0]]))
                continue
            gone = clear and v == tuple(clear)
            v = tuple(s >> 8 if depth == 16 else s * 255 // top for s in v)
            v = (v[0],) * 3 + v[1:] if kind in (0, 4) else v
            line.append(CLEAR if gone else premultiplied(v if len(v) == 4 else (*v, 255)))
        out.append(line)
    return bgra(out)


def apng_shows(w, h, frames):
    canvas, out = [[CLEAR] * w for _ in range(h)], []
    for n, f in enumerate(frames):
        before = [row[:] for row in canvas]
        for y, row in enumerate(f["rows"], f.get("y", 0)):
            for x, p in enumerate(row, f.get("x", 0)):
                p, under = premultiplied(p), canvas[y][x]
                canvas[y][x] = (
                    tuple(v + (u * (255 - p[3]) + 127) // 255 for v, u in zip(p, under)) if f.get("blend") else p
                )
        out.append(bgra(canvas))
        if f.get("dispose") == 1 or (f.get("dispose") == 2 and not n):
            for y, row in enumerate(f["rows"], f.get("y", 0)):
                for x, _ in enumerate(row, f.get("x", 0)):
                    canvas[y][x] = CLEAR
        elif f.get("dispose") == 2:
            canvas = before
    return b"".join(out)
