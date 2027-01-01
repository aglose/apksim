#!/usr/bin/env python3
"""Write art/res/dev/apksim/art/platform.txt and boot.txt from an SDK's android.jar.

The optional engine has no Android framework classes. This table gives it the public facts that guest code can
see without calling anything: every public platform type's superclass and interfaces, its kind and its enum
constants. Compile-time constants are left out, since a compiler copies them into the APK. Run it again for a
new API level. The SDK's stubs sort enum constants by name, so their real order comes from a runtime jar:

    python3 scripts/art-platform-table.py ~/Library/Android/sdk/platforms/android-37.0/android.jar \\
        work/lib/android-all-instrumented-*.jar

One line per type, sorted: NAME|FLAGS|SUPER|IFACE,IFACE|ENUM,CONSTANTS  FLAGS holds i (interface),
a (abstract), f (final), e (enum).
"""
import gzip
from pathlib import Path
import struct
import sys
import zipfile
import zlib

OUT = Path(__file__).resolve().parents[1] / "art/res/dev/apksim/art/platform.txt"
ROOTS = ("android/", "dalvik/", "javax/microedition/", "org/json/", "org/xmlpull/")
# The library packages the JDK supplies. Only the names are needed: HostApi hides every JDK class that is not here.
BOOT = OUT.with_name("boot.txt")
# Public and protected members of the platform types with the constants' values, for reflection. Read only when an app
# asks for a platform class's members: 64 blocks by CRC-32 of the class name, so a lookup unpacks a small part. The
# compressed sizes come first, as big-endian ints.
MEMBERS, BLOCKS = OUT.with_name("members.bin"), 64
# Not in the SDK, but handed to apps under an interface that is: the parent of a window's root view, and the object behind
# EGLContext.getGL(), which implements every version's interface.
GLES = "javax/microedition/khronos/opengles/"
HIDDEN_TYPES = ["android/view/ViewRootImpl|f|java/lang/Object|android/view/ViewParent,android/view/AttachedSurfaceControl|",
                GLES + "GLImpl||java/lang/Object|" + ",".join(GLES + i for i in ("GL10", "GL10Ext", "GL11", "GL11Ext", "GL11ExtensionPack")) + "|"]
# Hidden methods that AndroidX finds by name, and that Android still answers for apps of every target.
HIDDEN_MEMBERS = {"android/view/View": ["1 makeOptionalFitsSystemWindows ()V",
                                        "1 computeFitSystemWindows (Landroid/graphics/Rect;Landroid/graphics/Rect;)Z"]}
BOOT_ROOTS = ("java/", "javax/crypto/", "javax/net/", "javax/security/auth/", "javax/sql/", "javax/xml/", "org/w3c/dom/", "org/xml/sax/")

# Enum constants that Android keeps out of the SDK but that apps meet: values() returns them.
HIDDEN = {"android/text/Layout$Alignment": ["ALIGN_LEFT", "ALIGN_RIGHT"], "android/text/TextUtils$TruncateAt": ["END_SMALL"]}


def text(raw):
    """Modified UTF-8: NUL as C0 80 and surrogate pairs as two three-byte sequences."""
    return raw.replace(b"\xc0\x80", b"\0").decode("utf-8", "surrogatepass").encode("utf-16", "surrogatepass").decode("utf-16")


def describe(data):
    count = struct.unpack_from(">H", data, 8)[0]
    pool, at, i = [None] * count, 10, 1
    while i < count:
        tag = data[at]
        if tag == 1:
            size = struct.unpack_from(">H", data, at + 1)[0]
            pool[i] = text(data[at + 3:at + 3 + size])
            at += 3 + size
        elif tag in (3, 4, 5, 6):
            kind = {3: ">i", 4: ">f", 5: ">q", 6: ">d"}[tag]
            pool[i] = struct.unpack_from(kind, data, at + 1)[0]
            at += 1 + struct.calcsize(kind)
            i += tag > 4
        elif tag in (7, 8, 16, 19, 20):
            pool[i] = ("ref", struct.unpack_from(">H", data, at + 1)[0])
            at += 3
        elif tag == 12:
            pool[i] = struct.unpack_from(">HH", data, at + 1)
            at += 5
        elif tag == 15:
            at += 4
        else:
            at += 5
        i += 1

    def short():
        nonlocal at
        at += 2
        return struct.unpack_from(">H", data, at - 2)[0]

    def resolve(value):
        return pool[value[1]] if isinstance(value, tuple) else value

    access = short()
    name, parent = resolve(pool[short()]), short()
    parent = resolve(pool[parent]) if parent else ""
    faces = [resolve(pool[short()]) for _ in range(short())]
    fields, members = [], []
    for method in (False, True):
        for _ in range(short()):
            flags, member, kind = short(), pool[short()], pool[short()]
            value = None
            for _ in range(short()):
                attribute = pool[short()]
                if attribute == "ConstantValue":
                    value = resolve(pool[struct.unpack_from(">H", data, at + 4)[0]])
                at += 4 + struct.unpack_from(">I", data, at)[0]
            if not method and flags & 0x4000:
                fields.append(member)
            if flags & 5 and member != "<clinit>":
                line = f"{flags & 0xffff:x} {member} {kind}"
                if value is not None:
                    line += f" {value!r}" if not isinstance(value, str) else " " + value.replace("\\", "\\\\").replace("\n", "\\n")
                members.append(line)
    if name.endswith("package-info") or not access & 1:
        return None
    marks = "".join(mark for bit, mark in ((0x200, "i"), (0x400, "a"), (0x10, "f"), (0x4000, "e")) if access & bit)
    return name, marks, parent, ",".join(faces), fields, members


def pack(members):
    """The member table from (class name, text) pairs."""
    blocks = [""] * BLOCKS
    for name, text in members:
        blocks[zlib.crc32(name.encode()) % BLOCKS] += name + "\n" + text
    packed = [gzip.compress(b.encode("utf-8", "surrogatepass"), 9, mtime=0) for b in blocks]
    return b"".join(struct.pack(">I", len(b)) for b in packed) + b"".join(packed)


def main():
    with zipfile.ZipFile(sys.argv[1]) as jar:
        types = [describe(jar.read(n)) for n in jar.namelist() if n.startswith(ROOTS) and n.endswith(".class")]
        boot = [describe(jar.read(n)) for n in jar.namelist() if n.startswith(BOOT_ROOTS) and n.endswith(".class")]
    names = sorted(t[0] for t in boot if t)
    BOOT.write_text("\n".join(names) + "\n", encoding="utf-8", newline="\n")
    print(f"{BOOT}: {len(names)} types")
    lines = list(HIDDEN_TYPES)
    with zipfile.ZipFile(sys.argv[2]) as runtime:
        known = set(runtime.namelist())
        for name, marks, parent, faces, fields, _ in filter(None, types):
            if "e" in marks and name + ".class" in known:
                order = describe(runtime.read(name + ".class"))[4]
                fields.sort(key=lambda f: order.index(f) if f in order else len(order))
            fields += HIDDEN.get(name, [])
            lines.append("|".join((name, marks, parent, faces, ",".join(fields))))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("\n".join(sorted(lines)) + "\n", encoding="utf-8", newline="\n")
    members = [(t[0], "".join("\t" + m + "\n" for m in t[5] + HIDDEN_MEMBERS.get(t[0], []))) for t in sorted(filter(None, types)) if t[5]]
    MEMBERS.write_bytes(pack(members))
    print(f"{MEMBERS}: {sum(m[1].count(chr(9)) for m in members)} members, {MEMBERS.stat().st_size} bytes")
    print(f"{OUT}: {len(lines)} types, {OUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
