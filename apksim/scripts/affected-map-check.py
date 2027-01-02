#!/usr/bin/env python3
"""Check affected.py's recording and selection on DEX containers without a build or simulator."""
import os, struct, tempfile, zipfile

import affected


def dex(names, version=b"041"):
    """Like DexContainer.kt, put all string data after the last header. Each class names its own source."""
    header = 0x78 if version == b"041" else 0x70
    stride = header + 8 + 4 + 32  # two string IDs, one type ID, one class definition
    data = bytearray(stride * len(names))
    for i, name in enumerate(names):
        base = i * stride
        strings = base + header
        data[base:base + 8] = b"dex\n" + version + b"\0"
        struct.pack_into("<3I", data, base + 0x20, stride, header, 0x12345678)
        struct.pack_into("<4I", data, base + 0x38, 2, strings, 1, strings + 8)
        struct.pack_into("<2I", data, base + 0x60, 1, strings + 12)
        struct.pack_into("<8I", data, strings + 12, 0, 1, 0xffffffff, 0, 1, 0, 0, 0)
        for j, text in enumerate((f"Lp/{name};", f"{name}.kt")):
            struct.pack_into("<I", data, strings + 4 * j, len(data))
            data.extend(bytes([len(text)]) + text.encode() + b"\0")
    struct.pack_into("<I", data, base + 0x20, len(data) - base)
    if version == b"041":
        for offset in range(0, base + 1, stride):
            struct.pack_into("<2I", data, offset + 0x70, len(data), offset)
    return data


with tempfile.TemporaryDirectory() as folder:
    apk = os.path.join(folder, "app.apk")
    deps = os.path.join(folder, "deps.gz")
    container = dex(["One", "Two"])

    def pack(data):
        with zipfile.ZipFile(apk, "w") as z:
            z.writestr("classes.dex", dex(["Three"], b"039"))
            z.writestr("classes2.dex", data)

    pack(container)
    lines = [affected.PREFIX + line for line in (
        "P\tp/", "C\t0\tp.One", "C\t1\tp.Two", "T\tp.Test\tone\t0", "T\tp.Test\ttwo\t1")]
    affected.write_deps(deps, [lines], [apk])
    doc = affected.read_deps(deps)
    assert doc["named"] == 1, doc
    changed, notes = affected.affected_classes(doc, [("src/main/kotlin/p/Two.kt", None)])
    listing = [("p.Test", "one"), ("p.Test", "two")]
    assert affected.select(doc, listing, changed) == ([("p.Test", "two")], 0), (doc, notes)
    assert set(doc["sources"]) == {"p/One.kt", "p/Two.kt", "p/Three.kt"}, doc

    def rejected(data):
        pack(data)
        try:
            affected.source_map([apk], ["p/"])
        except SystemExit as e:
            assert "classes2.dex" in str(e), e
        else:
            raise AssertionError("accepted a partial source map")

    # Never return just the first class, even when the next header cannot be read.
    second = struct.unpack_from("<I", container, 0x20)[0]
    truncated = container.copy()
    struct.pack_into("<I", truncated, 0x20, len(truncated) - 8)
    rejected(truncated)
    for offset, value in ((4, b"042\0"), (4, b"039\0"), (0x20, 0), (0x20, len(container)),
                          (0x24, 112), (0x70, second), (0x74, 0), (0x60, 0), (0x64, len(container))):
        broken = container.copy()
        struct.pack_into("<4s" if isinstance(value, bytes) else "<I", broken, second + offset, value)
        rejected(broken)

print("ok   DEX 041 source maps, affected test selection and invalid containers")
