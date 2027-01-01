#!/usr/bin/env python3
"""What do real apps need of the system? Reads the Mach-O files of .ipa files and lists what they import from each library.

    python3 swift/demand.py -o DIR [--have build/sdk.tbd] [--kit build/ApksimKit.dylib] APP.ipa|MACHO|FOLDER...

It reads names only: nothing of an app is run or unpacked to disk, and nothing is disassembled. An app is an .ipa (with its
extensions and embedded frameworks), or a folder of loose Mach-O files, which counts as one. What an app gets from its own
bundle is no demand and is left out, and so are the copies of Swift's libraries that apps for iOS before 12.2 carry.

DIR gets, as tab-separated files with a header line:
    apps.tsv             each app: version, iOS versions, encrypted or not, size, imports per library
    dylibs.tsv           each library that an app links: in how many apps, in how many only weakly
    libs/<Library>.tsv   its symbols, the most wanted first: number of apps, how many of them import it weakly, kind, symbol,
                         demangled name, the apps. libswiftFoundation counts as Foundation, where its symbols are since iOS 15.
    requirements.tsv     protocol requirements that the apps' witness tables name, `hidden` for those with a leading underscore
    opaque.tsv           descriptors of opaque result types (`some View` of a library's function)
    types.tsv            types and protocols of the libraries that the apps name, by their descriptors and metadata
    internals.tsv        underscored names, which came into the apps with inlined code
    targets.tsv          with --have: each app and what it still lacks, the one that lacks least first; `strong` symbols stop a real
                         loader, weak ones an app can do without
    covered.tsv          with --have: for each library, how many of its symbols are in that list
    missing-objc.tsv     with --have: Objective-C classes that are not in that list (an exported-symbol list in .tbd form)
    missing-c.tsv        with --have: functions and constants that are not in it, without those of Swift's and the C++ runtime
    missing-selectors.tsv  with --kit: selectors that apps send, do not define themselves, and that the library does not know
    summary.json         the numbers

`swift-demangle` comes from --demangle, $APKSIM_SWIFT_TOOLCHAIN/usr/bin or the PATH; without it the demangled column is empty.
"""
import argparse
import collections
import json
import os
import pathlib
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import zipfile

MAX_FILE = 1 << 30          # of one Mach-O file
MAX_SELECTORS = 1 << 20
MAGIC64, FAT, FAT64 = b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"
ARM64 = 0x0100000C
LOAD, WEAK, REEXPORT, UPWARD, LAZY = 0xC, 0x80000018, 0x8000001F, 0x80000023, 0x20
SPECIAL = {0: "(self)", -1: "(main executable)", -2: "(flat lookup)", -3: "(weak lookup)"}
ALIAS = {"libswiftFoundation": "Foundation"}


class Damaged(Exception):
    pass


def cstr(b, at, limit=1 << 16):
    if not 0 <= at < len(b):
        raise Damaged("a name outside the file")
    end = b.find(b"\0", at, at + limit)
    if end < 0:
        raise Damaged("a name without an end")
    return b[at:end].decode("utf-8", "replace")


def uleb(b, at):
    value = shift = 0
    while True:
        byte = b[at]
        at += 1
        value |= (byte & 0x7F) << shift
        shift += 7
        if byte < 0x80:
            return value, at
        if shift > 63:
            raise Damaged("a number that is too long")


class MachO:
    """The arm64 slice: libs [(install name, weak)], imports {(symbol, library name): weak}, selectors sent and defined."""

    def __init__(self, data):
        try:
            self.parse(data)
        except (struct.error, IndexError, OverflowError) as e:
            raise Damaged(f"cut off or damaged ({e})") from None

    def parse(self, data):
        if data[:4] in (FAT, FAT64):
            wide = data[:4] == FAT64
            n = struct.unpack_from(">I", data, 4)[0]
            for i in range(min(n, 64)):
                cpu, sub, off, size = struct.unpack_from(">iiQQ" if wide else ">iiII", data, 8 + i * (32 if wide else 20))
                if cpu == ARM64 and (sub & 0xFFFFFF) != 2:  # 2: arm64e
                    data = data[off:off + size]
                    break
            else:
                raise Damaged("no arm64 code in it")
        if data[:4] != MAGIC64 or struct.unpack_from("<i", data, 4)[0] != ARM64:
            raise Damaged("not an arm64 Mach-O file")
        self.data = data
        self.libs, self.own_name, self.encrypted, self.platform, self.min_os, self.sdk = [], None, False, None, None, None
        self.segments, self.sections = [], {}
        info = fixups = symtab = None
        ncmds, at = struct.unpack_from("<I", data, 16)[0], 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", data, at)
            if size < 8:
                raise Damaged("a load command without a size")
            if cmd == 0x19:
                name, vm, vmsize, off, fsize = struct.unpack_from("<16sQQQQ", data, at + 8)
                self.segments.append((vm, vmsize, off, fsize))
                for k in range(struct.unpack_from("<I", data, at + 64)[0]):
                    s, g, addr, sz, soff = struct.unpack_from("<16s16sQQI", data, at + 72 + k * 80)
                    self.sections[s.rstrip(b"\0").decode("latin-1")] = (addr, sz, soff)
            elif cmd in (LOAD, WEAK, REEXPORT, UPWARD, LAZY):
                self.libs.append((cstr(data, at + struct.unpack_from("<I", data, at + 8)[0]), cmd == WEAK))
            elif cmd == 0xD:
                self.own_name = cstr(data, at + struct.unpack_from("<I", data, at + 8)[0])
            elif cmd == 0x2:
                symtab = struct.unpack_from("<IIII", data, at + 8)
            elif cmd in (0x22, 0x80000022):
                info = struct.unpack_from("<10I", data, at + 8)
            elif cmd == 0x80000034:
                fixups = struct.unpack_from("<II", data, at + 8)
            elif cmd == 0x2C:
                self.encrypted = struct.unpack_from("<I", data, at + 16)[0] != 0
            elif cmd == 0x32:
                self.platform, low, sdk = struct.unpack_from("<III", data, at + 8)
                self.min_os, self.sdk = (f"{v >> 16}.{v >> 8 & 255}" for v in (low, sdk))
            elif cmd == 0x25:
                self.platform = 2
                self.min_os, self.sdk = (f"{v >> 16}.{v >> 8 & 255}" for v in struct.unpack_from("<II", data, at + 8))
            at += size
        self.base = min((vm for vm, _, _, fsize in self.segments if fsize), default=0)
        self.imports = {}
        if fixups:
            self.chained(*fixups)
        elif info:
            for off, size, weak in ((info[2], info[3], False), (info[4], info[5], True), (info[6], info[7], False)):
                self.bind(data[off:off + size], weak)
        elif symtab:
            self.undefined(symtab)
        self.sent, self.defined = set(), set()
        try:
            self.objc()
        except (struct.error, IndexError, OverflowError, Damaged):
            pass  # the imports are what counts

    def add(self, name, ordinal, weak):
        """An app's symbols can be weak in one place and strong in another: strong wins."""
        lib = SPECIAL.get(ordinal) or (self.libs[ordinal - 1][0] if 0 < ordinal <= len(self.libs) else "(unknown library)")
        weak = bool(weak or (0 < ordinal <= len(self.libs) and self.libs[ordinal - 1][1]))
        self.imports[name, lib] = self.imports.get((name, lib), True) and weak

    def chained(self, off, size):
        b = self.data[off:off + size]
        _, _, imports, symbols, count, form, packed = struct.unpack_from("<7I", b, 0)
        if packed:
            raise Damaged("compressed symbol names, which are not supported")
        width = {1: 4, 2: 8, 3: 16}.get(form)
        if not width or count * width > len(b):
            raise Damaged(f"an unknown list of imports (format {form})")
        for i in range(count):
            if form == 3:
                v = struct.unpack_from("<Q", b, imports + i * width)[0]
                ordinal, weak, name = v & 0xFFFF, v >> 16 & 1, v >> 32
                ordinal -= 0x10000 if ordinal > 0xFFF0 else 0
            else:
                v = struct.unpack_from("<I", b, imports + i * width)[0]
                ordinal, weak, name = v & 0xFF, v >> 8 & 1, v >> 9
                ordinal -= 0x100 if ordinal > 0xF0 else 0
            self.add(cstr(b, symbols + name), ordinal, weak)

    def bind(self, b, coalesced):
        """The opcodes of LC_DYLD_INFO. `coalesced`: C++ symbols that are looked up everywhere, most of them the app's own."""
        at, ordinal, name, weak = 0, 0, None, False
        while at < len(b):
            op, imm = b[at] & 0xF0, b[at] & 0xF
            at += 1
            if op == 0x10:
                ordinal = imm
            elif op == 0x20:
                ordinal, at = uleb(b, at)
            elif op == 0x30:
                ordinal = imm - 16 if imm else 0
            elif op == 0x40:
                name = cstr(b, at)
                at += len(name.encode("utf-8", "replace")) + 1
                weak = imm & 1
            elif op in (0x60, 0x70, 0x80, 0xA0):
                _, at = uleb(b, at)
            elif op == 0xC0:
                _, at = uleb(b, at)
                _, at = uleb(b, at)
            elif op == 0xD0:
                raise Damaged("threaded binding, which arm64 apps do not use")
            if op in (0x90, 0xA0, 0xB0, 0xC0) and name is not None and not coalesced:
                self.add(name, ordinal, weak)

    def undefined(self, symtab):
        off, count, strings, size = symtab
        names = self.data[strings:strings + size]
        for i in range(count):
            at, kind, _, desc, _ = struct.unpack_from("<IBBHQ", self.data, off + i * 16)
            if not kind & 0xE0 and kind & 0xE == 0 and kind & 1:
                ordinal = desc >> 8
                self.add(cstr(names, at), {0xFF: -1, 0xFE: -2}.get(ordinal, ordinal), desc & 0x40)

    # ---- Objective-C metadata: which selectors the code sends, and which methods it brings itself ----
    def at(self, vm):
        for start, _, off, fsize in self.segments:
            if start <= vm < start + fsize:
                return off + vm - start
        raise Damaged("an address outside the file")

    def pointer(self, vm):
        """A pointer as the file has it: plain, or a link of a fixup chain whose target is an address or an offset."""
        v = struct.unpack_from("<Q", self.data, self.at(vm))[0]
        if v >> 63:
            return 0  # bound to another library
        v &= (1 << 36) - 1
        return v if v >= self.base or not v else v + self.base

    def pointers(self, section):
        vm, size, _ = self.sections.get(section, (0, 0, 0))
        for i in range(min(size // 8, MAX_SELECTORS)):
            yield self.pointer(vm + i * 8)

    def methods(self, vm):
        if not vm:
            return
        flags, count = struct.unpack_from("<II", self.data, self.at(vm))
        relative, size = flags >> 31, flags & 0xFFFC
        for i in range(min(count, MAX_SELECTORS)):
            entry = vm + 8 + i * size
            if relative:
                name = self.pointer(entry + struct.unpack_from("<i", self.data, self.at(entry))[0])
            else:
                name = self.pointer(entry)
            self.defined.add(cstr(self.data, self.at(name)))

    def objc(self):
        for target in self.pointers("__objc_selrefs"):
            if target:
                self.sent.add(cstr(self.data, self.at(target)))
        for cls in self.pointers("__objc_classlist"):
            for c in (cls, self.pointer(cls)):  # and the metaclass, for the class methods
                ro = self.pointer(c + 32) & ~7
                if ro:
                    self.methods(self.pointer(ro + 32))
        for category in self.pointers("__objc_catlist"):
            self.methods(self.pointer(category + 16))
            self.methods(self.pointer(category + 24))


def library(name):
    last = name.rsplit("/", 1)[-1].removesuffix(".dylib")
    return ALIAS.get(last, last)


class App:
    def __init__(self, path):
        self.path, self.name = path, path.name.removesuffix(".ipa")
        self.version = self.identifier = self.min_os = self.sdk = ""
        self.files, self.skipped, self.encrypted, self.simulator = [], [], False, False
        self.links = {}                 # install name -> weakly in every file that links it
        self.imports = {}               # (symbol, library) -> weak
        self.sent, self.defined = set(), set()
        machos, own = [], set()  # the bundle's own libraries
        for name, data in self.read():
            if re.search(r"(^|/)libswift\w*\.dylib$", name):
                self.skipped.append(name)
                continue
            try:
                m = MachO(data)
            except Damaged as e:
                print(f"{self.name}: {name}: {e}", file=sys.stderr)
                self.skipped.append(name)
                continue
            m.data = None
            machos.append((name, m, len(data)))
            own.add(library(name))
            self.encrypted |= m.encrypted
            self.simulator |= m.platform == 7
            self.min_os, self.sdk = self.min_os or m.min_os or "", self.sdk or m.sdk or ""
        self.files = [(n, size) for n, _, size in machos]
        for name, m, _ in machos:
            # A library with another path than the system's is the app's, also where it is missing (a folder of loose files).
            inside = {n for n, _ in m.libs if not n.startswith(("/System/", "/usr/")) and not library(n).startswith("libswift")
                      or library(n) in own}
            for n, weak in m.libs:
                if n not in inside:
                    self.links[n] = self.links.get(n, True) and weak
            for (symbol, lib), weak in m.imports.items():
                if lib not in inside and lib not in SPECIAL.values():
                    key = symbol, library(lib)
                    self.imports[key] = self.imports.get(key, True) and weak
            self.sent |= m.sent
            self.defined |= m.defined

    def read(self):
        """(name, content) of every Mach-O file."""
        if self.path.is_dir():
            files = sorted(p for p in self.path.rglob("*") if p.is_file() and not p.is_symlink())
        elif zipfile.is_zipfile(self.path):
            with zipfile.ZipFile(self.path) as z:
                plists = [i for i in z.infolist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", i.filename)]
                if plists and plists[0].file_size < 1 << 22:
                    try:
                        p = plistlib.loads(z.read(plists[0]))
                        self.version = str(p.get("CFBundleShortVersionString", ""))
                        self.identifier = str(p.get("CFBundleIdentifier", ""))
                        self.min_os = str(p.get("MinimumOSVersion", ""))
                        self.sdk = str(p.get("DTSDKName", "")).removeprefix("iphoneos")
                    except (plistlib.InvalidFileException, ValueError, AttributeError):
                        pass
                for i in z.infolist():
                    if i.is_dir() or i.file_size < 4096 or i.file_size > MAX_FILE:
                        continue
                    with z.open(i) as f:
                        head = f.read(4)
                        if head in (MAGIC64, FAT, FAT64):
                            yield i.filename, head + f.read(MAX_FILE)
            return
        else:
            files = [self.path]
        for p in files:
            with p.open("rb") as f:
                if f.read(4) in (MAGIC64, FAT, FAT64):
                    yield str(p.relative_to(self.path.parent)), p.read_bytes()


def kind(symbol):
    if symbol.startswith(("_$s", "_$S")):
        return "swift"
    if symbol.startswith("_OBJC_"):
        return "objc"
    return "c++" if symbol.startswith(("__Z", "___cxa", "___gxx")) else "c"


def demangle(tool, symbols):
    symbols = [s for s in symbols if kind(s) == "swift"]
    if not tool or not symbols:
        return {}
    out = subprocess.run([tool], input="\n".join(symbols) + "\n", stdout=subprocess.PIPE, text=True, check=True).stdout.split("\n")
    return {s: d for s, d in zip(symbols, out) if s != d}


def write(path, header, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        for r in [header, *rows]:
            f.write("\t".join(re.sub(r"[\t\n\r]", " ", str(c)) for c in r) + "\n")


def exported(tbd):
    return set(re.findall(r"'([^']+)'", tbd.read_text()))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("apps", nargs="+", type=pathlib.Path)
    p.add_argument("-o", "--out", required=True, type=pathlib.Path)
    p.add_argument("--have", type=pathlib.Path, action="append", default=[], help="a .tbd with what we offer, or a text file of names")
    p.add_argument("--kit", type=pathlib.Path, help="our frameworks' library, for the selectors it knows")
    p.add_argument("--demangle", help="path of swift-demangle")
    a = p.parse_args()
    toolchain = os.environ.get("APKSIM_SWIFT_TOOLCHAIN")
    tool = a.demangle or (f"{toolchain}/usr/bin/swift-demangle" if toolchain else shutil.which("swift-demangle"))
    if not tool:
        print("no swift-demangle: names stay as they are", file=sys.stderr)
    apps = []
    for path in a.apps:
        try:
            app = App(path)
        except (OSError, zipfile.BadZipFile, RuntimeError, NotImplementedError) as e:  # the last two: zip features Python lacks
            print(f"{path}: {e}", file=sys.stderr)
            continue
        if app.files:
            apps.append(app)
            print(f"{app.name}: {len(app.files)} Mach-O files, {len(app.imports)} imports", file=sys.stderr)
        else:
            print(f"{path}: no Mach-O file for arm64", file=sys.stderr)
    if not apps:
        sys.exit("nothing to read")

    wanted = collections.defaultdict(dict)  # (symbol, library) -> {app: weak}
    for app in apps:
        for key, weak in app.imports.items():
            wanted[key][app.name] = weak
    names = demangle(tool, sorted({s for s, _ in wanted}))
    rows = sorted(((len(by), sum(by.values()), kind(s), s, names.get(s, ""), " ".join(sorted(by)), lib)
                   for (s, lib), by in wanted.items()), key=lambda r: (-r[0], r[3]))
    header = ["apps", "weak_in", "kind", "symbol", "demangled", "in"]
    libs = collections.defaultdict(list)
    for r in rows:
        libs[r[6]].append(r[:6])
    if (a.out / "libs").is_dir():
        shutil.rmtree(a.out / "libs")
    for lib, r in libs.items():
        write(a.out / "libs" / (re.sub(r"[^\w.+-]", "_", lib) + ".tsv"), header, r)

    write(a.out / "apps.tsv", ["app", "identifier", "version", "min_ios", "sdk", "encrypted", "simulator", "machos", "kilobytes",
                               "swift_symbols", "other_symbols", "libraries"],
          [[x.name, x.identifier, x.version, x.min_os, x.sdk, int(x.encrypted), int(x.simulator), len(x.files),
            sum(n for _, n in x.files) >> 10, sum(kind(s) == "swift" for s, _ in x.imports),
            sum(kind(s) != "swift" for s, _ in x.imports),
            " ".join(f"{k}:{n}" for k, n in collections.Counter(lib for _, lib in x.imports).most_common())] for x in apps])
    links = collections.defaultdict(dict)
    for x in apps:
        for n, weak in x.links.items():
            links[n][x.name] = weak
    write(a.out / "dylibs.tsv", ["apps", "weak_in", "library", "in"],
          sorted(([len(by), sum(by.values()), n, " ".join(sorted(by))] for n, by in links.items()), key=lambda r: (-r[0], r[2])))

    # Swift: what is not public API, but in the apps' binaries.
    lib_header = ["library", *header]
    swift = [r for r in rows if r[2] == "swift"]
    hidden = re.compile(r"[. ](static )?_[A-Za-z]")
    requirements = [r for r in swift if re.search(r"^(method descriptor|associated (type|conformance) descriptor|base conformance "
                                                  r"descriptor|default associated)", r[4]) and "protocol requirements" not in r[4]]
    write(a.out / "requirements.tsv", ["hidden", *lib_header],
          sorted(([int(bool(hidden.search(r[4]))), r[6], *r[:6]] for r in requirements), key=lambda r: (-r[0], r[1], -r[2])))
    opaque = [r for r in swift if r[3].endswith("MQ")]
    write(a.out / "opaque.tsv", lib_header, [[r[6], *r[:6]] for r in opaque])
    internals = [r for r in swift if hidden.search(r[4])]
    write(a.out / "internals.tsv", lib_header, [[r[6], *r[:6]] for r in internals])

    types = collections.defaultdict(lambda: [set(), set()])
    for r in swift:
        m = re.fullmatch(r"(nominal type descriptor|type metadata accessor|type metadata|metaclass|protocol descriptor) for ([\w.]+)", r[4])
        if m:
            t = types[r[6], m[2]]
            t[0].update(r[5].split())
            t[1].add("protocol" if m[1].startswith("protocol") else "type")
    write(a.out / "types.tsv", ["library", "apps", "kind", "name", "in"],
          sorted(([lib, len(t[0]), min(t[1]), n, " ".join(sorted(t[0]))] for (lib, n), t in types.items()), key=lambda r: (-r[1], r[0], r[3])))

    summary = {"apps": len(apps), "libraries": {}, "swiftui_and_core": len({r[3] for r in rows if r[6] in ("SwiftUI", "SwiftUICore")}),
               "opaque": len(opaque), "hidden_requirements": sum(bool(hidden.search(r[4])) for r in requirements)}
    for lib, r in sorted(libs.items(), key=lambda x: -len(x[1])):
        summary["libraries"][lib] = {"symbols": len(r), "in_two_or_more_apps": sum(x[0] > 1 for x in r),
                                     "swift": sum(x[2] == "swift" for x in r), "apps": len({n for x in r for n in x[5].split()})}
    if a.have:
        have = set()
        for path in a.have:
            have |= exported(path) if path.suffix == ".tbd" else set(path.read_text().split())
        lacking = [r for r in rows if r[3] not in have]
        counts = collections.Counter(r[6] for r in lacking)
        strong = collections.Counter(r[6] for r in lacking if r[1] < r[0])
        write(a.out / "covered.tsv", ["library", "symbols", "there", "missing", "missing_strong"],
              [[lib, len(r), len(r) - counts[lib], counts[lib], strong[lib]] for lib, r in sorted(libs.items(), key=lambda x: -len(x[1]))])
        absent = {(r[3], r[6]) for r in lacking}
        targets = []
        for x in apps:
            strong_here = [(s, lib) for s, lib in x.imports if (s, lib) in absent and not x.imports[s, lib]]
            weak_here = sum((s, lib) in absent and w for (s, lib), w in x.imports.items())
            by_kind = collections.Counter(kind(s) for s, _ in strong_here)
            targets.append([x.name, len(strong_here), weak_here, by_kind["swift"], by_kind["objc"], by_kind["c"], by_kind["c++"],
                            sum(lib in ("SwiftUI", "SwiftUICore") for _, lib in strong_here),
                            " ".join(f"{k}:{n}" for k, n in collections.Counter(lib for _, lib in strong_here).most_common())])
        write(a.out / "targets.tsv", ["app", "strong", "weak", "swift", "objc", "c", "c++", "swiftui", "libraries"], sorted(targets, key=lambda r: r[1]))
        classes = collections.defaultdict(lambda: [set(), set(), set()])
        for r in lacking:
            m = re.match(r"_OBJC_(?:META)?CLASS_\$_(.*)", r[3])
            if m:
                c = classes[m[1]]
                c[0].update(r[5].split())
                c[1].add(r[6])
                c[2].update(x for x in r[5].split() if not wanted[r[3], r[6]][x])
        write(a.out / "missing-objc.tsv", ["apps", "strong_in", "class", "library", "in"],
              sorted(([len(c[0]), len(c[2]), n, "/".join(sorted(c[1])), " ".join(sorted(c[0]))] for n, c in classes.items()),
                     key=lambda r: (-r[0], r[2])))
        functions = [r for r in lacking if r[2] == "c" and not re.match(r"__?swift", r[3])]
        write(a.out / "missing-c.tsv", ["apps", "weak_in", "symbol", "library", "in"], [[r[0], r[1], r[3], r[6], r[5]] for r in functions])
        summary["missing_objc_classes"], summary["missing_c"] = len(classes), len(functions)
    if a.kit:
        known = set()
        for lib in sorted(a.kit.parent.glob(a.kit.stem + "*.dylib")):  # and the frameworks that are libraries of their own
            data = lib.read_bytes()
            _, size, off = MachO(data).sections["__objc_methname"]
            known.update(data[off:off + size].decode("utf-8", "replace").split("\0"))
        lacking = collections.defaultdict(list)
        for x in apps:
            for s in x.sent - x.defined - known:
                lacking[s].append(x.name)
        write(a.out / "missing-selectors.tsv", ["apps", "selector", "in"],
              sorted(([len(by), s, " ".join(sorted(by))] for s, by in lacking.items()), key=lambda r: (-r[0], r[1])))
        summary["missing_selectors"] = len(lacking)
    (a.out / "summary.json").write_text(json.dumps(summary, indent=1) + "\n")
    print(json.dumps({k: v for k, v in summary.items() if k != "libraries"}))


if __name__ == "__main__":
    main()
