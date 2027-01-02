#!/usr/bin/env python3
"""Rebuild art/res/dev/apksim/art/framework.zip, the platform theme data of the optional art engine, and protected.txt and permission-table.txt beside it.

    python3 scripts/art-framework-table.py ANDROID_SDK/platforms/android-37.0/android.jar

App themes inherit from android:Theme.* and android:Widget.*, whose values live in the device, not in the APK.
This keeps the public resource values an app can inherit or name: styles, dimensions, colours, integers, booleans,
fractions, arrays, strings (those an app can name in every language) and the public row layouts, with the small XML selectors, shapes and curves they refer to,
and what art/kit's widgets name (run it again after adding one of those), and the texts and icons of the permissions, their groups and the package "android" itself.
It keeps each bitmap once, in the phone's density where there is one. It drops the other translations, the wallpaper and mouse pointers, layouts no app can name, code and device-specific variants. Resource IDs are unchanged.
The data comes from the Android Open Source Project (Apache License 2.0, see THIRD-PARTY-NOTICES.md).
"""
import re
import struct
import sys
import zipfile
from pathlib import Path

KEEP = {"style", "dimen", "color", "integer", "bool", "fraction", "array", "string", "id", "drawable",
        "anim", "animator", "interpolator", "attr", "plurals", "transition", "layout", "menu", "mipmap",
        "^attr-private"} # attributes no app can name, which the platform's own styles set
FILES = ("color", "drawable", "anim", "animator", "interpolator", "transition", "layout", "menu", "mipmap")


def u16(b, p): return struct.unpack_from("<H", b, p)[0]
def u32(b, p): return struct.unpack_from("<I", b, p)[0]


def pool(b, p):
    count, flags, start = u32(b, p + 8), u32(b, p + 16), u32(b, p + 20)
    out = []
    for i in range(count):
        at = p + start + u32(b, p + u16(b, p + 2) + 4 * i)
        if flags & 256:
            at += 2 if b[at] > 127 else 1
            n = b[at]; at += 1
            if n > 127:
                n = (n & 127) << 8 | b[at]; at += 1
            out.append(b[at:at + n].decode("utf-8", "replace"))
        else:
            n = u16(b, at); at += 2
            if n > 32767:
                n = (n & 32767) << 16 | u16(b, at); at += 2
            out.append(b[at:at + 2 * n].decode("utf-16-le", "replace"))
    return out


def write_pool(strings):
    body, offsets = bytearray(), []
    for s in strings:
        offsets.append(len(body))
        raw = s.encode("utf-8")
        chars = len(s.encode("utf-16-le")) // 2
        for n in (chars, len(raw)):
            body += bytes([n >> 8 | 128, n & 255]) if n > 127 else bytes([n])
        body += raw + b"\0"
    while len(body) % 4: body += b"\0"
    head = 28 + 4 * len(strings)
    return struct.pack("<HHIIIIII", 1, 28, head + len(body), len(strings), 0, 256, head, 0) \
        + b"".join(struct.pack("<I", o) for o in offsets) + bytes(body)


def wanted(cfg):
    """Keep default, orientation, night, size and version variants of a phone or TV."""
    size = u32(cfg, 0)
    cfg = cfg[:size] + bytes(max(0, 64 - size))
    if u32(cfg, 4) or u32(cfg, 8) or cfg[13] or u32(cfg, 16) or cfg[36:].strip(b"\0"): return False
    density = u16(cfg, 14)
    if density not in (0, 160, 240, 320, 480, 65534, 65535): return False
    return cfg[29] & 15 in (0, 1, 4)


def translation(cfg):
    """Whether a variant is one for a language and nothing else. en-XA and ar-XB are made up, for testing layouts."""
    size = u32(cfg, 0)
    cfg = cfg[:size] + bytes(max(0, 64 - size))
    if not u32(cfg, 8) or cfg[8:12] in (b"enXA", b"arXB"): return False
    return not (cfg[4:8] + cfg[12:36] + cfg[48:]).strip(b"\0")


def public(jar):
    """The integer constants of android.R's nested classes."""
    out = []
    for name in jar.namelist():
        if not name.startswith("android/R$"): continue
        b, at, i = jar.read(name), 10, 1
        count = struct.unpack_from(">H", b, 8)[0]
        while i < count:
            tag = b[at]
            if tag == 3: out.append(struct.unpack_from(">I", b, at + 1)[0])
            if tag == 1: at += 3 + struct.unpack_from(">H", b, at + 1)[0]
            else: at += {3: 5, 4: 5, 5: 9, 6: 9, 7: 3, 8: 3, 9: 5, 10: 5, 11: 5, 12: 5, 15: 4, 16: 3, 17: 5, 18: 5}[tag]
            i += 2 if tag in (5, 6) else 1
    return [i for i in out if i >> 24 == 1]


def kit(paths):
    """The resources art/kit's own platform widgets look up by name: string literals of the sources that use Res, and what the engine asks for with identifier()."""
    said = set()
    for f in (Path(__file__).resolve().parent.parent / "art/kit/src").rglob("*.java"):
        text = f.read_text()
        if "Res." in text: said |= set(re.findall(r'"([A-Za-z][A-Za-z0-9_.]{3,})"', text))
    for f in (Path(__file__).resolve().parent.parent / "art/src").rglob("*.java"):
        said |= set(re.findall(r'identifier\("([A-Za-z0-9_.]+)", "\w+", "android"\)', f.read_text()))
    starts = tuple(s for s in said if s.endswith("_"))
    return [i for i, items in paths.items() if any(key in said or key.startswith(starts) for key, _, _ in items)]


def references(b):
    """Resource IDs named by one compiled XML file."""
    out, at = [], 8
    while at < len(b):
        if u16(b, at) == 0x102:
            for i in range(u16(b, at + 28)):
                q = at + 16 + u16(b, at + 24) + i * u16(b, at + 26)
                if b[q + 15] == 1: out.append(u32(b, q + 16))
        at += u32(b, at + 4)
    return out


def protected(b):
    """The broadcasts only the system may send, which the platform's own manifest lists."""
    strings, out, at = [], set(), 8
    while at < len(b):
        if u16(b, at) == 1: strings = pool(b, at)
        if u16(b, at) == 0x102 and strings[u32(b, at + 20)] == "protected-broadcast":
            q = at + 16 + u16(b, at + 24)
            out |= {strings[u32(b, q + i * u16(b, at + 26) + 8)] for i in range(u16(b, at + 28)) if strings[u32(b, q + i * u16(b, at + 26) + 4)] == "name"}
        at += u32(b, at + 4)
    return sorted(out)


def permissions(b):
    """The permissions and the groups of the platform's own manifest: the lines of permission-table.txt, and the resources they and its <application> name."""
    strings, found, named, at = [], {"permission": [], "permission-group": []}, [], 8
    while at < len(b):
        if u16(b, at) == 1: strings = pool(b, at)
        if u16(b, at) == 0x102 and strings[u32(b, at + 20)] in (*found, "application"):
            q, tag, attrs = at + 16 + u16(b, at + 24), strings[u32(b, at + 20)], {}
            for p in range(q, q + u16(b, at + 28) * u16(b, at + 26), u16(b, at + 26)):
                attrs[strings[u32(b, p + 4)]] = strings[u32(b, p + 16)] if b[p + 15] == 3 else u32(b, p + 16)
            resources = [attrs.get(key, 0) for key in ("label", "icon", "description")]
            named += resources
            if tag == "application":
                at += u32(b, at + 4)
                continue
            flags = attrs.get("permissionFlags" if tag == "permission" else "permissionGroupFlags", 0)
            numbers = [attrs.get("protectionLevel", 0), attrs.get("priority", 0), flags] + resources
            found[tag].append(" ".join([attrs["name"], attrs.get("permissionGroup", "-")] + [hex(n) if n > 9 else str(n) for n in numbers]))
        at += u32(b, at + 4)
    return ["permissions"] + ["  " + line for line in found["permission"]] + ["groups"] + ["  " + line for line in found["permission-group"]], [i for i in named if i]


def read(b, p, types, entries, translated):
    """Add one package's types and wanted entries, and the strings of the other languages."""
    names = pool(b, p + u32(b, p + 268))
    types += names[len(types):]
    keys = pool(b, p + u32(b, p + 276))
    end, at = p + u32(b, p + 4), p + u16(b, p + 2)
    while at < end:
        if u16(b, at) == 0x201 and u32(b, at) and names[b[at + 8] - 1] in KEEP:
            kind = b[at + 8]
            types[kind - 1] = names[kind - 1] # in the packages before, one with no name
            head, count, base = u16(b, at + 2), u32(b, at + 12), at + u32(b, at + 16)
            cfg = b[at + 20:at + head]
            other = names[kind - 1] == "string" and translation(cfg)
            if other or wanted(cfg):
                items = {}
                for i in range(count):
                    if b[at + 9] & 1:
                        index, off = u16(b, at + head + 4 * i), 4 * u16(b, at + head + 4 * i + 2)
                    elif b[at + 9] & 2:
                        index, off = i, u16(b, at + head + 2 * i)
                        off = -1 if off == 65535 else 4 * off
                    else:
                        index, off = i, struct.unpack_from("<i", b, at + head + 4 * i)[0]
                    if off < 0: continue
                    e = base + off
                    flags = u16(b, e + 2)
                    if flags & 1:
                        n = u32(b, e + 12)
                        items[index] = (keys[u32(b, e + 4)], u32(b, e + 8),
                                        [(u32(b, q), b[q + 7], u32(b, q + 8)) for q in range(e + u16(b, e), e + u16(b, e) + 12 * n, 12)])
                    elif flags & 8:
                        items[index] = (keys[u16(b, e)], None, (flags >> 8, u32(b, e + 4)))
                    else:
                        v = e + u16(b, e)
                        items[index] = (keys[u32(b, e + 4)], None, (b[v + 3], u32(b, v + 4)))
                if items: (translated if other else entries).setdefault(kind, []).append((cfg, items))
        at += u32(b, at + 4)


def main():
    jar = zipfile.ZipFile(sys.argv[1])
    listed = Path(__file__).resolve().parent.parent / "art/res/dev/apksim/art/protected.txt"
    listed.write_text("# Broadcasts only the system may send, from the platform's manifest (scripts/art-framework-table.py).\n" + "\n".join(protected(jar.read("AndroidManifest.xml"))) + "\n")
    lines, asked = permissions(jar.read("AndroidManifest.xml"))
    listed.with_name("permission-table.txt").write_text("# The platform's permissions and groups, from its manifest (scripts/art-framework-table.py): name, group, level, priority, flags,\n"
        "# and the resources of the label, the icon and the description.\n" + "\n".join(lines) + "\n")
    b = jar.read("resources.arsc")
    strings = pool(b, 12)
    p = 12 + u32(b, 16)
    types, entries, translated = [], {}, {}
    # The numbered resources, then a package for each release's staged ones, with type numbers of their own.
    while p < len(b):
        if u16(b, p) == 0x200: read(b, p, types, entries, translated)
        p += u32(b, p + 4)

    # Follow references from every style and public scalar, and copy the XML files they reach.
    names, paths = set(jar.namelist()), {}
    for kind, variants in entries.items():
        for _, items in variants:
            for index, item in items.items():
                paths.setdefault(1 << 24 | kind << 16 | index, []).append(item)
    seen, queue = set(), [i for i in paths if types[(i >> 16 & 255) - 1] in ("style", "id", "attr", "^attr-private")] + public(jar) + kit(paths) + asked
    while queue:
        item = queue.pop()
        if item in seen: continue
        seen.add(item)
        for _, parent, payload in paths.get(item, []):
            values = [payload] if parent is None else [(1, parent)] + [(t, d) for _, t, d in payload]
            for tag, data in values:
                if tag in (1, 7): queue.append(data) # 7: to an API the SDK has not numbered for good
                if tag == 3 and strings[data].startswith("res/") and strings[data].endswith(".xml") and strings[data] in names:
                    queue += references(jar.read(strings[data]))
    for kind, variants in entries.items():
        for _, items in variants:
            for index in [i for i in items if 1 << 24 | kind << 16 | i not in seen]: del items[index]

    # Of the translations, public strings, widget text and the labels and descriptions of permissions.
    named = set(public(jar) + kit(paths) + asked)
    for kind, variants in translated.items():
        for cfg, items in variants:
            kept = {i: item for i, item in items.items() if 1 << 24 | kind << 16 | i in named}
            if kept: entries[kind].append((cfg, kept))

    out_strings, index_of, out_keys, key_of, files = [], {}, [], {}, set()
    def intern(value, table, where):
        if value not in where:
            where[value] = len(table)
            table.append(value)
        return where[value]
    def value(kind, item):
        tag, data = item
        if tag == 7: tag = 1
        if tag == 3:
            text = strings[data]
            if text.startswith("res/") and text.endswith(".xml") and types[kind - 1] in FILES: files.add(text)
            data = intern(text, out_strings, index_of)
        return tag, data
    def bitmap(payload): return payload[0] == 3 and strings[payload[1]].endswith((".png", ".webp", ".jpg"))
    # One density is enough: the reader scales a bitmap as Android does. The phone's own, or else the next best.
    densities, best = (320, 480, 240, 160, 65535, 65534, 0), {}
    for kind, variants in entries.items():
        for cfg, items in variants:
            for index, (key, parent, payload) in items.items():
                if parent is None and bitmap(payload) and strings[payload[1]] in names:
                    rank = densities.index(u16(cfg, 14))
                    at = kind << 16 | index
                    if key != "default_wallpaper" and not key.startswith("pointer_"): best[at] = min(best.get(at, 9), rank)
    out = []
    dropped = 0
    for kind, variants in sorted(entries.items()):
        name = types[kind - 1]
        size = 1 + max((max(items) for _, items in variants if items), default=-1)
        for cfg, items in variants:
            if not items: continue
            body, offsets = bytearray(), [0xffffffff] * size
            few = translation(cfg)
            for index, (key, parent, payload) in sorted(items.items()):
                if name in ("attr", "^attr-private"): # names only: attribute formats are a tooling concern
                    parent, payload = None, (16, 0)
                if parent is None and bitmap(payload):
                    if densities.index(u16(cfg, 14)) != best.get(kind << 16 | index):
                        dropped += 1
                        continue
                    files.add(strings[payload[1]])
                offsets[index] = len(body)
                k = intern(key, out_keys, key_of)
                if parent is None:
                    tag, data = value(kind, payload)
                    body += struct.pack("<HHIHBBI", 8, 0, k, 8, 0, tag, data)
                else:
                    body += struct.pack("<HHIII", 16, 1, k, parent, len(payload))
                    for attr, tag, data in payload:
                        tag, data = value(kind, (tag, data))
                        body += struct.pack("<IHBBI", attr, 8, 0, tag, data)
            head = 20 + len(cfg)
            # A language has few of the type's entries: list those (the format's "sparse" flag), not a place for each.
            places = [struct.pack("<HH", i, o // 4) for i, o in enumerate(offsets) if o != 0xffffffff] if few \
                else [struct.pack("<I", o) for o in offsets]
            start = head + 4 * len(places)
            out.append(struct.pack("<HHIBBHII", 0x201, head, start + len(body), kind, few, 0, len(places), start) + cfg
                       + b"".join(places) + bytes(body))
    type_pool, key_pool = write_pool(types), write_pool(out_keys)
    package = struct.pack("<I", 1) + "android".encode("utf-16-le").ljust(256, b"\0") \
        + struct.pack("<IIIII", 288, 0, 288 + len(type_pool), 0, 0)
    content = type_pool + key_pool + b"".join(out)
    package = struct.pack("<HHI", 0x200, 288, 288 + len(content)) + package + content
    main_pool = write_pool(out_strings)
    table = struct.pack("<HHII", 2, 12, 12 + len(main_pool) + len(package), 1) + main_pool + package

    target = Path(__file__).resolve().parent.parent / "art/res/dev/apksim/art/framework.zip"
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        def add(name, data): z.writestr(zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0)), data, zipfile.ZIP_DEFLATED, 9)
        add("resources.arsc", table)
        for f in sorted(files): add(f, jar.read(f))
    print(f"{target}: table {len(table) >> 10} KiB, {len(files)} files, {dropped} bitmaps left out, "
          f"{target.stat().st_size >> 10} KiB zipped")


if __name__ == "__main__":
    main()
