"""A film to show on a material: that of CheckVideo. And a scene of OpenUSD as a binary layer and as a package, made here as the public specification has them."""
import pathlib
import shutil
import struct
import zlib
from collections import Counter


def lz4(data):
    """One block, behind the 0 that says there is only one."""
    out, at, start, seen = bytearray(b"\0"), 0, 0, {}

    def piece(literals, back=0, count=0):
        def more(n):
            while n >= 255:
                out.append(255)
                n -= 255
            out.append(n)
        out.append(min(15, len(literals)) << 4 | (min(15, count - 4) if back else 0))
        if len(literals) >= 15:
            more(len(literals) - 15)
        out.extend(literals)
        if back:
            out.extend(struct.pack("<H", back))
            if count >= 19:
                more(count - 19)
    while at + 12 < len(data):
        old = seen.get(data[at:at + 4])
        seen[data[at:at + 4]] = at
        if old is None or at - old > 65535:
            at += 1
            continue
        n = 4
        while at + n < len(data) - 5 and data[old + n] == data[at + n]:
            n += 1
        piece(data[start:at], at - old, n)
        at += n
        start = at
    piece(data[start:])
    return bytes(out)


def integers(values):
    steps = [b - a for a, b in zip([0] + values, values)]
    common = Counter(steps).most_common(1)[0][0]
    codes, rest = bytearray((len(values) * 2 + 7) // 8), b""
    for i, s in enumerate(steps):
        code = 0 if s == common else 1 if -128 <= s < 128 else 2 if -32768 <= s < 32768 else 3
        codes[i // 4] |= code << i % 4 * 2
        rest += b"" if not code else struct.pack("<" + " bhi"[code], s)
    packed = lz4(struct.pack("<i", common) + codes + rest)
    return struct.pack("<Q", len(packed)) + packed


class Crate:
    def __init__(self):
        self.out, self.tokens, self.strings, self.fields, self.sets = bytearray(88), [";-)"], [], [], []
        self.specs = {}  # path: form, fields
        self.paths = ["/"]

    def token(self, t):
        if t not in self.tokens:
            self.tokens.append(t)
        return self.tokens.index(t)

    def string(self, t):
        k = self.token(t)
        if k not in self.strings:
            self.strings.append(k)
        return self.strings.index(k)

    def path(self, p):
        if p not in self.paths:
            self.paths.append(p)
        return self.paths.index(p)

    def put(self, data):
        while len(self.out) % 8:
            self.out.append(0)
        at = len(self.out)
        self.out += data
        return at

    def rep(self, kind, payload, array=0, inside=0, packed=0):
        return payload | kind << 48 | array << 63 | inside << 62 | packed << 61

    def value(self, v):
        kind, v = v
        one = lambda k, data: self.rep(k, int.from_bytes(data, "little"), inside=1)
        if kind == "token": return self.rep(11, self.token(v), inside=1)
        if kind == "string": return self.rep(10, self.string(v), inside=1)
        if kind == "asset": return self.rep(12, self.token(v), inside=1)
        if kind == "specifier": return self.rep(42, v, inside=1)
        if kind == "bool": return self.rep(1, v, inside=1)
        if kind == "int": return one(3, struct.pack("<i", v))
        if kind == "float": return one(8, struct.pack("<f", v))
        if kind == "double": return one(9, struct.pack("<f", v))
        if kind == "small3": return one(24, struct.pack("<3b", *v))
        if kind == "double3": return self.rep(23, self.put(struct.pack("<3d", *v)))
        if kind == "float3": return self.rep(24, self.put(struct.pack("<3f", *v)))
        if kind == "tokens": return self.rep(41, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<I", self.token(t)) for t in v)))
        if kind == "token[]": return self.rep(11, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<I", self.token(t)) for t in v)), array=1)
        if kind == "float3[]": return self.rep(24, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<3f", *p) for p in v)), array=1)
        if kind == "float2[]": return self.rep(20, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<2f", *p) for p in v)), array=1)
        if kind == "int[]": return self.rep(3, self.put(struct.pack("<Q", len(v)) + integers(v)), array=1, packed=1)
        if kind == "paths": return self.rep(34, self.put(struct.pack("<BQ", 3, len(v)) + b"".join(struct.pack("<I", self.path(p)) for p in v)))
        if kind == "choice":
            return self.rep(45, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<II", self.string(a), self.string(b)) for a, b in v.items())))
        if kind == "samples":
            times = self.rep(48, self.put(struct.pack("<Q", len(v)) + b"".join(struct.pack("<d", t) for t in v)))
            values = b"".join(struct.pack("<Q", self.value(x)) for x in v.values())
            return self.rep(46, self.put(struct.pack("<qQqQ", 8, times, 8, len(v)) + values))
        if kind in ("dictionary", "references"):  # an entry is a name, the way to its value, and that
            entries = lambda d: struct.pack("<Q", len(d)) + b"".join(struct.pack("<IqQ", self.string(k), 8, r) for k, r in [(k, self.value(x)) for k, x in d.items()])
            if kind == "dictionary":
                return self.rep(31, self.put(entries(v)))
            return self.rep(35, self.put(struct.pack("<BQ", 3, len(v)) + b"".join(struct.pack("<IIdd", self.string(a), self.path(p), 0, 1) + e for a, p, e in [(a, p, entries(d)) for a, p, d in v])))
        if kind == "loop":  # a reference whose own data goes on for ever: each entry jumps back to where it began
            return self.rep(35, self.put(struct.pack("<BQIIddQIq", 3, 1, self.string(""), self.path(v), 0, 1, 1 << 62, 0, -12) + bytes(64)))
        raise ValueError(kind)

    def spec(self, path, form, **fields):
        self.path(path)
        self.specs[path] = form, [(self.token(k), self.value(v)) for k, v in fields.items()]

    def children(self, path):
        def above(p):
            if p.endswith("}"):
                return p[:p.rindex("{")]
            dot, slash, brace = p.rfind("."), p.rfind("/"), p.rfind("}")
            return p[:dot] if dot > max(slash, brace) else p[:brace + 1] if brace > slash else p[:slash]
        return [p for p in self.paths if p != "/" and (above(p) or "/") == path]

    def finish(self):
        index, element, jump = [], [], []

        def walk(path):
            me = len(index)
            name = "" if path == "/" else path[path.rindex("{"):] if path.endswith("}") else path[max(path.rfind("/"), path.rfind("."), path.rfind("}")) + 1:]
            index.append(self.path(path)), jump.append(-2)
            element.append((-1 if "." in path else 1) * self.token(name) if name else self.token("/"))
            kids = self.children(path)
            for i, k in enumerate(kids):
                at = len(index)
                walk(k)
                last, alone = i + 1 == len(kids), len(index) == at + 1
                jump[at] = (-2 if alone else -1) if last else 0 if alone else len(index) - at
            if path == "/":
                jump[me] = -1 if kids else -2
        walk("/")
        sets, forms, starts, pathsOf = [], [], [], []
        for path, (form, fields) in self.specs.items():
            pathsOf.append(self.path(path)), forms.append(form), starts.append(len(sets))
            for f in fields:
                self.fields.append(f)
                sets.append(len(self.fields) - 1)
            sets.append(-1)
        toc = []

        def section(name, data):
            toc.append((name, self.put(data), len(data)))
        q = lambda n: struct.pack("<Q", n)
        words = b"".join(t.encode() + b"\0" for t in self.tokens)
        packed = lz4(words)
        section("TOKENS", q(len(self.tokens)) + q(len(words)) + q(len(packed)) + packed)
        section("STRINGS", q(len(self.strings)) + b"".join(struct.pack("<I", s) for s in self.strings))
        reps = lz4(b"".join(q(r) for _, r in self.fields))
        section("FIELDS", q(len(self.fields)) + integers([k for k, _ in self.fields]) + q(len(reps)) + reps)
        section("FIELDSETS", q(len(sets)) + integers(sets))
        section("PATHS", q(len(self.paths)) + q(len(index)) + integers(index) + integers(element) + integers(jump))
        section("SPECS", q(len(forms)) + integers(pathsOf) + integers(starts) + integers(forms))
        at = self.put(q(len(toc)) + b"".join(n.encode().ljust(16, b"\0") + q(a) + q(s) for n, a, s in toc))
        self.out[:24] = b"PXR-USDC" + bytes([0, 8, 0, 0, 0, 0, 0, 0]) + q(at)
        return bytes(self.out)


def scene():
    c, attribute, prim, relation = Crate(), 1, 6, 8
    prims = lambda *names: ("tokens", list(names))
    c.spec("/", 7, defaultPrim=("token", "World"), upAxis=("token", "Z"), metersPerUnit=("double", 1), startTimeCode=("double", 0), endTimeCode=("double", 48), timeCodesPerSecond=("double", 24), primChildren=prims("World"))
    c.spec("/World", prim, specifier=("specifier", 0), typeName=("token", "Xform"), primChildren=prims("Square", "Ball", "Paint"), variantSelection=("choice", {"color": "blue"}))
    c.spec("/World{color=}", 11)
    for name, rgb in (("red", (1, 0, 0)), ("blue", (0, 0, 1))):
        c.spec("/World{color=%s}" % name, 10)
        c.spec("/World{color=%s}Ball" % name, prim, specifier=("specifier", 1))
        c.spec("/World{color=%s}Ball.primvars:displayColor" % name, attribute, typeName=("token", "color3f[]"), default=("float3[]", [rgb]))
    c.spec("/World/Square", prim, specifier=("specifier", 0), typeName=("token", "Mesh"))
    at = "/World/Square."
    c.spec(at + "points", attribute, typeName=("token", "point3f[]"), default=("float3[]", [(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)]))
    c.spec(at + "faceVertexCounts", attribute, typeName=("token", "int[]"), default=("int[]", [4]))
    c.spec(at + "faceVertexIndices", attribute, typeName=("token", "int[]"), default=("int[]", [0, 1, 2, 3]))
    c.spec(at + "primvars:st", attribute, typeName=("token", "texCoord2f[]"), interpolation=("token", "faceVarying"), default=("float2[]", [(0, 0), (1, 0), (1, 1), (0, 1)]))
    c.spec(at + "xformOp:translate", attribute, typeName=("token", "double3"), default=("double3", (-2.5, 0, 0)), timeSamples=("samples", {0: ("double3", (-2.5, 0, 0)), 48: ("double3", (-2.5, 4, 0))}))
    c.spec(at + "xformOpOrder", attribute, typeName=("token", "token[]"), default=("token[]", ["xformOp:translate"]))
    c.spec(at + "material:binding", relation, targetPaths=("paths", ["/World/Paint"]))
    c.spec("/World/Ball", prim, specifier=("specifier", 0), typeName=("token", "Sphere"))
    c.spec("/World/Ball.xformOp:translate", attribute, typeName=("token", "float3"), default=("small3", (2, -1, 0)))
    c.spec("/World/Ball.xformOpOrder", attribute, typeName=("token", "token[]"), default=("token[]", ["xformOp:translate"]))
    c.spec("/World/Paint", prim, specifier=("specifier", 0), typeName=("token", "Material"), primChildren=prims("Surface", "Picture"))
    c.spec("/World/Paint.outputs:surface", attribute, typeName=("token", "token"), connectionPaths=("paths", ["/World/Paint/Surface.outputs:surface"]))
    s = "/World/Paint/Surface"
    c.spec(s, prim, specifier=("specifier", 0), typeName=("token", "Shader"))
    c.spec(s + ".info:id", attribute, typeName=("token", "token"), default=("token", "UsdPreviewSurface"))
    c.spec(s + ".inputs:diffuseColor", attribute, typeName=("token", "color3f"), default=("small3", (0, 0, 0)))
    c.spec(s + ".inputs:emissiveColor", attribute, typeName=("token", "color3f"), connectionPaths=("paths", ["/World/Paint/Picture.outputs:rgb"]))
    c.spec(s + ".outputs:surface", attribute, typeName=("token", "token"))
    s = "/World/Paint/Picture"
    c.spec(s, prim, specifier=("specifier", 0), typeName=("token", "Shader"))
    c.spec(s + ".info:id", attribute, typeName=("token", "token"), default=("token", "UsdUVTexture"))
    c.spec(s + ".inputs:file", attribute, typeName=("token", "asset"), default=("asset", "./pictures/two.png"))
    c.spec(s + ".outputs:rgb", attribute, typeName=("token", "float3"))
    return c.finish()


def damaged():
    c = Crate()
    c.spec("/", 7, primChildren=("tokens", ["Loop"]))
    c.spec("/Loop", 6, specifier=("specifier", 0), typeName=("token", "Xform"), references=("loop", "/Loop"))
    return c.finish()


def png(rows):
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", len(rows[0]) // 3, len(rows), 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + bytes(r) for r in rows))) + chunk(b"IEND", b"")


def package(files):
    """A zip whose files are stored as they are, each from a multiple of 64 bytes on."""
    out, table = bytearray(), b""
    for name, data in files:
        n, crc, at = name.encode(), zlib.crc32(data), len(out)
        more = -(at + 30 + len(n)) % 64
        more += 64 if 0 < more < 4 else 0
        extra = struct.pack("<HH", 0x1986, more - 4) + bytes(more - 4) if more else b""
        sizes = struct.pack("<IIIHH", crc, len(data), len(data), len(n), len(extra))
        out += struct.pack("<IHHHHH", 0x04034B50, 20, 0, 0, 0, 0) + sizes + n + extra + data
        table += struct.pack("<IHHHHHH", 0x02014B50, 20, 20, 0, 0, 0, 0) + struct.pack("<IIIHH", crc, len(data), len(data), len(n), 0) + struct.pack("<HHHII", 0, 0, 0, 0, at) + n
    return bytes(out) + table + struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(files), len(files), len(table), len(out), 0)


def build(stage, *tools):
    stage = pathlib.Path(stage)
    shutil.copy(pathlib.Path(__file__).parent.parent / "CheckVideo/Resources/numbers.mp4", stage)
    layer = scene()
    (stage / "damaged.usdc").write_bytes(damaged())
    (stage / "binary.usdc").write_bytes(layer)
    (stage / "whole.usdz").write_bytes(package([("scene.usdc", layer), ("pictures/two.png", png([(0, 255, 0) * 8] * 4 + [(0, 0, 255) * 8] * 4))]))
