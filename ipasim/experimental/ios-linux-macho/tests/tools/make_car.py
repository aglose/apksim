#!/usr/bin/env python3
"""Reads and writes compiled asset catalogs (Assets.car), for test apps on a machine without Xcode.

In an app's apps/<Name>/resources.py (see "Test resources" in build.py):

    def build(app, nib, car):
        c = car.Catalog()
        c.image("Logo", car.picture(40, 40, lambda x, y: (255, 0, 0, 255)), scale=2, method="lzfse")
        c.image("Logo", other, scale=2, dark=True)
        c.color("Accent", (1, 0.5, 0, 1), dark=(0.5, 0.25, 0, 1))
        c.data("config", b"{}", uti="public.json")
        c.write(app)

Methods of compression: raw rle zip lzvn lzfse palette deepmap2 deepmap2-palette deepmap2-raw (gray only). LZFSE's own entropy coding is not
written here (its streams hold LZVN blocks), so only real catalogs test that part of the decoder.

    make_car.py FILE.car...      prints names and renditions
    make_car.py --check FILE...  reads each catalog, writes it again and compares: does the writer know it all?
"""

import collections
import pathlib
import struct
import sys
import zlib


class Bad(Exception):
    pass


# ---- The container: numbered blocks, some with names, and trees of blocks. Big endian. ----
class Store:
    def __init__(self):
        self.blocks, self.names = [b""], {}

    def add(self, data, name=None):
        self.blocks.append(bytes(data))
        if name:
            self.names[name] = len(self.blocks) - 1
        return len(self.blocks) - 1

    def tree(self, name, entries, page=4096):
        """entries: [(key bytes, or a number that stands for itself; value bytes)], in order."""
        entries = [(k if isinstance(k, int) else self.add(k), self.add(v)) for k, v in entries]
        room = (page - 12) // 8
        leaves = [entries[i:i + room] for i in range(0, len(entries), room)] or [[]]
        first = len(self.blocks)
        for i, leaf in enumerate(leaves):
            after, before = first + i + 1 if i + 1 < len(leaves) else 0, first + i - 1 if i else 0
            body = b"".join(struct.pack(">II", v, k) for k, v in leaf)
            self.add((struct.pack(">HHII", 1, len(leaf), after, before) + body).ljust(page, b"\0"))
        root = first
        if len(leaves) > 1:
            body = b"".join(struct.pack(">II", first + i, leaf[-1][0]) for i, leaf in enumerate(leaves[:-1]))
            body += struct.pack(">I", first + len(leaves) - 1)
            root = self.add((struct.pack(">HHII", 0, len(leaves) - 1, 0, 0) + body).ljust(page, b"\0"))
        self.add(b"tree" + struct.pack(">IIIIB", 1, root, page, len(entries), 0), name)

    def bytes(self):
        out, index = bytearray(512), []
        for b in self.blocks:
            index.append((len(out), len(b)) if b else (0, 0))
            out += b
            out += b"\0" * (-len(out) % 4)
        names = struct.pack(">I", len(self.names)) + b"".join(
            struct.pack(">IB", i, len(n)) + n.encode() for n, i in self.names.items())
        at_names = len(out)
        out += names
        table = (
            struct.pack(">I", len(index))
            + b"".join(struct.pack(">II", *e) for e in index)
            + struct.pack(">III", 0, 0, 0)
        )
        at_table = len(out)
        out += table
        out[:32] = b"BOMStore" + struct.pack(">6I", 1, len(self.blocks), at_table, len(table), at_names, len(names))
        return bytes(out)


class Reader:
    def __init__(self, b):
        if b[:8] != b"BOMStore":
            raise Bad("not a BOM store")
        _, _, table, _, names, _ = struct.unpack_from(">6I", b, 8)
        self.b = b
        self.index = [
            struct.unpack_from(">II", b, table + 4 + 8 * i) for i in range(struct.unpack_from(">I", b, table)[0])
        ]
        self.names, p = {}, names + 4
        for _ in range(struct.unpack_from(">I", b, names)[0]):
            i, n = struct.unpack_from(">IB", b, p)
            self.names[b[p + 5:p + 5 + n].decode()] = i
            p += 5 + n

    def block(self, i):
        at, n = self.index[i]
        return self.b[at:at + n]

    def named(self, name):
        return self.block(self.names[name]) if name in self.names else None

    def tree(self, name, plain_keys=False):
        head = self.named(name)
        if head is None:
            return None
        if head[:4] != b"tree":
            raise Bad(f"{name} is not a tree")
        page = struct.unpack_from(">I", head, 8)[0]
        while not struct.unpack_from(">H", self.block(page))[0]:
            page = struct.unpack_from(">I", self.block(page), 12)[0]
        out = []
        while page:
            b = self.block(page)
            _, count, page, _ = struct.unpack_from(">HHII", b)
            for i in range(count):
                value, key = struct.unpack_from(">II", b, 12 + 8 * i)
                out.append((key if plain_keys else self.block(key), self.block(value)))
        return out


# ---- Compression ----
def lzvn(data):
    """Greedy, with one candidate for each four bytes: small and simple rather than tight."""
    out, last, start, p = bytearray(), {}, 0, 0

    def literals(end):
        nonlocal start
        while end - start:
            n = min(end - start, 271)
            out.extend([0xE0, n - 16] if n >= 16 else [0xE0 | n])
            out.extend(data[start:start + n])
            start += n
    while p + 4 <= len(data):
        key = data[p:p + 4]
        at = last.get(key)
        last[key] = p
        if at is None or p - at > 65535:
            p += 1
            continue
        n = 4
        while p + n < len(data) and data[at + n] == data[p + n]:
            n += 1
        tail = (p - start) % 4 if p - start < 4 else 0
        if p - start > 3:
            literals(p)
        first = min(n, (10, 8, 6, 4)[tail])  # the other combinations are different opcodes
        out.extend([tail << 6 | (first - 3) << 3 | 7, (p - at) & 255, (p - at) >> 8])
        out.extend(data[p - tail:p])
        rest = n - first
        while rest:
            m = min(rest, 271)
            out.extend([0xF0, m - 16] if m >= 16 else [0xF0 | m])
            rest -= m
        p += n
        start = p
    literals(len(data))
    return bytes(out) + b"\x06" + bytes(7)


def lzfse(data):
    if len(data) < 16:
        return b"bvx-" + struct.pack("<I", len(data)) + data + b"bvx$"
    packed = lzvn(data)
    return b"bvxn" + struct.pack("<II", len(data), len(packed)) + packed + b"bvx$"


def rle(rows, size):
    """A table of the rows' places, then runs: equal rows share theirs."""
    out, places, known = bytearray(), [], {}
    head = 12 + 4 * len(rows)
    for row in rows:
        if row not in known:
            known[row] = head + len(out)
            pixels = [row[i:i + size] for i in range(0, len(row), size)]
            i = 0
            while i < len(pixels):
                n = 1
                while i + n < len(pixels) and pixels[i + n] == pixels[i]:
                    n += 1
                if n > 1:
                    out += struct.pack("<I", 0x80000000 | n) + pixels[i]
                else:
                    while i + n < len(pixels) and pixels[i + n] != pixels[i + n - 1]:
                        n += 1
                    out += struct.pack("<I", n) + b"".join(pixels[i:i + n])
                i += n
        places.append(known[row])
    return struct.pack("<III", 1, len(rows), size) + struct.pack(f"<{len(places)}I", *places) + bytes(out)


def table_of(rows):
    pixels = [row[i:i + 4] for row in rows for i in range(0, len(row), 4)]
    colors = {c: i for i, c in enumerate(dict.fromkeys(pixels))}
    if len(colors) > 256:
        raise Bad("more than 256 colours")
    return colors, [colors[p] for p in pixels]


def palette(rows):
    colors, indices = table_of(rows)
    width = len(rows[0]) // 4
    body = bytearray()
    for y in range(len(rows)):
        line = indices[y * width:(y + 1) * width] + [0] * (width & 1)
        for i in range(0, len(line), 2):
            body += bytes([line[i + 1], line[i]])  # swapped pairs
    head = struct.pack("<IIH", 0xCAFEF00D, 1, len(colors)) + b"".join(c[::-1] for c in colors)
    return lzfse(head + bytes(body))


def deepmap2_raw(rows):  # as Xcode wrote a gray picture of one pixel: nothing is compressed, and no size stands before the pixels
    data = b"dmp2" + bytes([1, 1, 10, 2]) + struct.pack("<HH", len(rows[0]) // 2, len(rows)) + b"".join(rows)
    return struct.pack("<IIII", 1, 1, len(data), 0) + data


def deepmap2(rows, indexed):
    width, height = len(rows[0]) // 4, len(rows)
    head = b"dmp2" + bytes([4 if indexed else 3, 1, 10, 4]) + struct.pack("<HH", width, height)
    if indexed:
        colors, indices = table_of(rows)
        head += struct.pack("<HH", len(colors), 4) + b"".join(colors)
        body = lzfse(bytes(indices))
    else:
        body = lzfse(b"".join(rows))
    data = head + struct.pack("<I", len(body)) + body
    return struct.pack("<IIII", 1, 1, len(data), 0) + data


METHODS = {"raw": 0, "rle": 1, "zip": 2, "lzvn": 3, "lzfse": 4, "palette": 8, "deepmap2": 11, "deepmap2-palette": 11, "deepmap2-raw": 11}


def compress(rows, stride, method, size, chunks):
    """The MLEC record of an image; chunks: rows in each of its parts, None for one without parts."""
    number = METHODS[method]

    def part(some):
        if number in (0, 2, 3, 4):
            flat = b"".join(r.ljust(stride, b"\0") for r in some)
            return {0: lambda: flat, 2: lambda: zlib.compress(flat, 9), 3: lambda: lzvn(flat), 4: lambda: lzfse(flat)}[
                number
            ]()
        if method == "deepmap2-raw":
            return deepmap2_raw(some)
        return (
            rle(some, size)
            if number == 1
            else palette(some) if number == 8 else deepmap2(some, method.endswith("palette"))
        )
    if not chunks:
        body = part(rows)
        return b"MLEC" + struct.pack("<III", 0, number, len(body)) + body
    parts = [rows[i:i + chunks] for i in range(0, len(rows), chunks)]
    out = b"MLEC" + struct.pack("<III", 1, number, len(parts))
    for some in parts:
        body = part(some)
        out += b"KCBC" + struct.pack("<IIII", 0, 0, len(some), len(body)) + body
    return out


# ---- Catalogs ----
TOKENS = {
    n: i
    for i, n in enumerate(
        "look element part size direction placeholder value appearance dim1 dim2 state layer scale "
        "localization presentation idiom subtype identifier value2 state2 width height memory graphics "
        "gamut target weight glyph".split()
    )
}
KEY = ["appearance", "localization", "scale", "idiom", "subtype", "width", "height", "identifier", "element", "part"]
IDIOMS = {None: 0, "phone": 1, "pad": 2}
CLASSES = {None: 0, "compact": 1, "regular": 2}
IMAGE, COLOR = 181, 217
Picture = collections.namedtuple("Picture", "width height rows")  # rows of premultiplied BGRA


def picture(width, height, at):
    """at(x, y) gives (red, green, blue, alpha), 0..255, not premultiplied."""
    rows = []
    for y in range(height):
        row = bytearray()
        for x in range(width):
            r, g, b, a = at(x, y)
            row += bytes([(b * a + 127) // 255, (g * a + 127) // 255, (r * a + 127) // 255, a])
        rows.append(bytes(row))
    return Picture(width, height, rows)


def record(name, layout, data, width=0, height=0, scale=1, kind=b"\0\0\0\0", flags=0, space=1, tags=()):
    tags = b"".join(struct.pack("<II", t, len(v)) + v for t, v in tags)
    return (
        b"ISTC"
        + struct.pack("<IIIII", 1, flags, width, height, scale * 100)
        + kind[::-1]
        + struct.pack("<IIHH", space, 0, layout, 0)
        + name.encode()[:127].ljust(128, b"\0")
        + struct.pack("<IIII", len(tags), 1, 0, len(data))
        + tags
        + data
    )


class Catalog:
    def __init__(self, page=4096):
        self.page, self.facets, self.renditions, self.languages = page, {}, [], []

    def _add(self, name, part, value, dark=False, **attributes):
        if name not in self.facets:
            self.facets[name] = (part, len(self.facets) + 1000)
        language = attributes.pop("language", None)
        if language and language not in self.languages:
            self.languages.append(language)
        key = {"identifier": self.facets[name][1], "element": 85, "part": part, "appearance": int(dark),
               "localization": self.languages.index(language) + 1 if language else 0, **attributes}
        self.renditions.append((struct.pack(f"<{len(KEY)}H", *(key.get(k, 0) for k in KEY)), value))

    def image(self, name, pic, scale=1, idiom=None, dark=False, method="lzfse", mode="automatic", caps=None, tile=False,
              align=None, chunks=None, gray=False, width_class=None, height_class=None, language=None):
        """caps: (top, left, bottom, right) in pixels of a resizable image; align: the same, of an image's shadow."""
        w, h, rows = pic
        size = 2 if gray else 4
        if gray:
            rows = [b"".join(r[i:i + 1] + r[i + 3:i + 4] for i in range(0, len(r), 4)) for r in rows]
        stride = (w * size + 31) & ~31
        slices, layout = [(0, 0, w, h)], 12
        if caps:
            top, left, bottom, right = caps
            columns = [(0, left), (left, w - left - right), (w - right, right)]
            lines = [(0, bottom), (bottom, h - top - bottom), (h - top, top)]  # from the bottom
            if not top and not bottom:
                layout, lines = 20 if tile else 21, [(0, h)]
            elif not left and not right:
                layout, columns = 23 if tile else 24, [(0, w)]
            else:
                layout = 30 if tile else 31
            slices = [(x, y, a, b) for y, b in lines for x, a in columns]
        top, left, bottom, right = align or (0, 0, 0, 0)
        tags = [(1001, struct.pack("<I", len(slices)) + b"".join(struct.pack("<4I", *s) for s in slices)),
                (1003, struct.pack("<7I", 1, right, top, left, bottom, w, h)), (1004, struct.pack("<If", 0, 1.0)),
                (1007, struct.pack("<I", stride))]
        value = record(f"{name}.png", layout, compress(rows, stride, method, size, chunks), w, h, scale,
                       b"GA8 " if gray else b"ARGB", {"original": 0, "template": 8, "automatic": 16}[mode], tags=tags)
        self._add(name, IMAGE, value, dark, scale=scale, idiom=IDIOMS[idiom], width=CLASSES[width_class],
                  height=CLASSES[height_class], language=language)

    def file(self, name, data, kind="JPEG", width=0, height=0, scale=1, dark=False):
        """An image kept as its file: JPEG, PDF or SVG."""
        body = b"DWAR" + struct.pack("<II", 0, len(data)) + data
        vector = kind in ("PDF", "SVG")
        self._add(
            name,
            IMAGE,
            record(
                f"{name}.{kind.lower()}",
                9 if vector else 12,
                body,
                width,
                height,
                scale,
                kind.ljust(4).encode(),
                4 if vector else 0,
            ),
            dark,
            scale=scale,
        )

    def color(self, name, rgba, dark=None, space=1, idiom=None):
        for components, is_dark in ((rgba, False), (dark, True)):
            if components:
                body = (
                    b"RLOC"
                    + struct.pack("<IBBHI", 1, space, 0, 0, len(components))
                    + struct.pack(f"<{len(components)}d", *components)
                )
                self._add(name, COLOR, record(name, 1009, body), is_dark, idiom=IDIOMS[idiom])

    def data(self, name, data, uti="public.data", packed=False, idiom=None):
        body = lzfse(data) if packed else data
        kind = uti.encode() + b"\0"
        self._add(
            name,
            IMAGE,
            record(
                name,
                1000,
                b"DWAR" + struct.pack("<II", int(packed), len(body)) + body,
                kind=b"DATA",
                tags=[(1005, struct.pack("<II", len(kind), 0) + kind)],
            ),
            idiom=IDIOMS[idiom],
        )

    def model(self):
        entries = lambda pairs: b"".join(struct.pack("<HH", TOKENS[k], v) for k, v in pairs)
        facets = {n: struct.pack("<HHH", 0, 0, 3) + entries([("element", 85), ("part", part), ("identifier", i)])
                  for n, (part, i) in self.facets.items()}
        header = (
            b"RATC"
            + struct.pack("<IIII", 970, 17, 0, len(self.renditions))
            + b"tests/tools/make_car.py".ljust(384, b"\0")
            + bytes(16)
            + struct.pack("<IIII", 0, 2, 1, 2)
        )
        return {
            "CARHEADER": header,
            "KEYFORMAT": b"tmfk"
            + struct.pack("<II", 0, len(KEY))
            + struct.pack(f"<{len(KEY)}I", *(TOKENS[k] for k in KEY)),
            "FACETKEYS": sorted((n.encode(), v) for n, v in facets.items()),
            "RENDITIONS": sorted(self.renditions),
            "APPEARANCEKEYS": [(b"UIAppearanceAny", struct.pack("<H", 0)), (b"UIAppearanceDark", struct.pack("<H", 1))],
            "LOCALIZATIONKEYS": sorted((n.encode(), struct.pack("<H", i + 1)) for i, n in enumerate(self.languages)),
        }

    def bytes(self):
        return write(self.model(), self.page)

    def write(self, app):
        (pathlib.Path(app) / "Assets.car").write_bytes(self.bytes())


def write(model, page=4096):
    s = Store()
    for name, value in model.items():
        if isinstance(value, bytes):
            s.add(value, name)
        elif value is not None:
            s.tree(name, value, page)
    return s.bytes()


PLAIN_KEYS = ("BITMAPKEYS",)


def read(b):
    r = Reader(b)
    model = {}
    for name in r.names:
        head = r.named(name)
        model[name] = r.tree(name, name in PLAIN_KEYS) if head[:4] == b"tree" else head
    if model.get("CARHEADER", b"")[:4] != b"RATC" or "KEYFORMAT" not in model:
        raise Bad("not an asset catalog")
    return model


def key_names(model):
    n = struct.unpack_from("<I", model["KEYFORMAT"], 8)[0]
    tokens = list(struct.unpack_from(f"<{n}I", model["KEYFORMAT"], 12))
    other = model.get("KEYFORMATWORKAROUND")
    if other:
        tokens = [struct.unpack_from("<I", other, 4 * i)[0] or t for i, t in enumerate(tokens)]
    names = {v: k for k, v in TOKENS.items()}
    return [names.get(t, str(t)) for t in tokens]


def dump(model):
    names = {}
    for name, value in model["FACETKEYS"]:
        pairs = dict(struct.unpack_from("<HH", value, 6 + 4 * i) for i in range(struct.unpack_from("<H", value, 4)[0]))
        names[pairs.get(TOKENS["identifier"], 0)] = name.decode()
    keys = key_names(model)
    for key, value in model["RENDITIONS"]:
        k = dict(zip(keys, struct.unpack(f"<{len(key) // 2}H", key)))
        flags, w, h, scale = struct.unpack_from("<4I", value, 8)
        layout = struct.unpack_from("<H", value, 36)[0]
        data = value[184 + struct.unpack_from("<I", value, 168)[0]:]
        how = struct.unpack_from("<I", data, 8)[0] if data[:4] == b"MLEC" else ""
        print(
            names.get(k.get("identifier"), "?"),
            {a: b for a, b in k.items() if b and a not in ("identifier", "element")},
            f"{w}x{h}@{scale / 100:g}",
            value[24:28][::-1].decode("latin1"),
            f"layout {layout} flags {flags:#x}",
            data[:4].decode("latin1"),
            how,
            len(data),
        )


def main():
    checking = sys.argv[1:2] == ["--check"]
    bad = 0
    for path in sys.argv[2 if checking else 1:]:
        try:
            model = read(pathlib.Path(path).read_bytes())
            if not checking:
                dump(model)
                continue
            again = read(write(model))
            if again != model:
                raise Bad("differs when written again: " + ", ".join(k for k in model if again.get(k) != model[k]))
            print(
                f"{path}: {len(model['FACETKEYS'])} names, {len(model['RENDITIONS'])} renditions read and written again"
            )
        except (Bad, struct.error, IndexError, KeyError) as e:
            bad += 1
            print(f"{path}: {type(e).__name__} {e}")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
