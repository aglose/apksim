#!/usr/bin/env python3
"""Lists what an APK's arm64 .so files import that they do not provide themselves."""
import collections, ctypes, json, re, struct, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def body(text, name):
    """The body of the C function NAME (its closing brace is at the start of a line), or None."""
    m = re.search(r"^(?!typedef)[^\n;=]*\b%s\([^;{)]*\)\s*\{(.*?)^\}" % re.escape(name), text, re.S | re.M)
    return m[1] if m else None


ENTRY = re.compile(r'(?:\bE\(|\{)\s*"([A-Za-z_0-9]+)"\s*,')


def shim_symbols(mac):
    """The names the loader's shim answers for the target OS. Read by following bionic_lookup to the *_lookup functions
    it asks and the tables they walk, so that a name (or a table, or a lookup) added there needs no change here."""
    root = ROOT / ("native/bionic.c" if mac else "native/linux/bionic_linux.c")
    sources = {f: f.read_text() for f in [root, *sorted((ROOT / "native").glob("*.c"))]}
    names, todo, seen = set(), ["bionic_lookup"], set()
    while todo:
        fn = todo.pop()
        seen.add(fn)
        text, code = next(((t, b) for t in sources.values() for b in [body(t, fn)] if b is not None), (None, None))
        if code is None:
            raise ValueError("cannot find %s in native/" % fn)
        todo += [n for n in re.findall(r"\b(\w+_lookup)\(name\)", code) if n not in seen and n not in todo]
        found = set(re.findall(r'!strcmp\(name, "([^"]+)"\)', code))
        # A lookup may take a family by its prefix and walk a table of the rest of the names (`name + N`).
        prefix = re.search(r'strncmp\(name, "([^"]+)", (\d+)\)', code)
        prefix = prefix[1] if prefix and re.search(r"\bname \+ %s\b" % prefix[2], code) else ""
        for table in re.findall(r"sizeof\s*\(?(\w+)\)?\s*/\s*sizeof", code):
            m = re.search(r"\b%s\[[^\]]*\]\s*=\s*\{(.*?)^\s*\};" % table, code, re.S | re.M) \
                or re.search(r"\b%s\[[^\]]*\]\s*=\s*\{(.*?)^\s*\};" % table, text, re.S | re.M)
            found |= {prefix + n for n in ENTRY.findall(m[1])} if m else set()
        if not found and not (set(re.findall(r"\b(\w+_lookup)\(name\)", code)) - {fn}):
            raise ValueError("%s: no names found in native/" % fn)
        names |= found
    return names


def loader_tables(mac):
    """Match is_system_lib: every other DT_NEEDED name must come from the APK."""
    source = (ROOT / "native/elfloader.c").read_text()
    table = re.search(r"static int is_system_lib\([^)]*\)\s*\{\s*static const char \*sys\[\] = \{([^}]+)\}", source)
    if not table or not re.fullmatch(r'(?:\s*"[^"]+",)+\s*NULL', table[1]):
        raise ValueError("cannot read is_system_lib in native/elfloader.c")
    return {"system": re.findall(r'"([^"]+)"', table[1]), "shims": sorted(shim_symbols(mac))}


_hosts = None


def host_has(name):
    """What bionic_lookup asks the host for once no table has the name: dlsym(RTLD_DEFAULT) in a JVM, here the C library,
    libm, libz and libc++. Never a GL entry point: bionic_lookup refuses `gl[A-Z]*` (a desktop GL has no Android EGL
    context), so only a table serves one (glGetString), and the host has no EGL or OpenSL ES."""
    if re.match(r"(?:gl|egl)[A-Z]|SL_IID_|slCreateEngine", name):
        return False
    global _hosts
    if _hosts is None:
        # On a Mac by name, not through CDLL(None): what the Python build itself links is not the JVM's.
        _hosts = [] if sys.platform == "darwin" else [ctypes.CDLL(None)]
        for lib in (("/usr/lib/libSystem.B.dylib", "/usr/lib/libc++.1.dylib", "/usr/lib/libc++abi.dylib", "/usr/lib/libz.1.dylib")
                    if sys.platform == "darwin" else ("libz.so.1", "libm.so.6", "libstdc++.so.6", "libdl.so.2")):
            try:
                _hosts.append(ctypes.CDLL(lib))
            except OSError:
                pass
    for h in _hosts:
        try:
            h[name]
            return True
        except (AttributeError, OSError):
            pass
    return False


def missing(libs, shim):
    """Strong imports unresolved even assuming all the APK's matching libraries are loaded."""
    provided = {s for _, _, defined, _ in libs.values() for s in defined}
    imports = {lib: set(und) - weak for lib, (_, und, _, weak) in libs.items()}
    absent = {s for s in set().union(*imports.values()) - provided - shim if not host_has(s)}
    return {lib: sorted(symbols & absent) for lib, symbols in sorted(imports.items()) if symbols & absent}


def parse(d):
    if d[:6] != b'\x7fELF\x02\x01':
        raise ValueError("expected a little-endian ELF64 library")
    phoff = struct.unpack_from('<Q', d, 32)[0]; phes, phn = struct.unpack_from('<HH', d, 54)
    segs = []; dyn = None
    for i in range(phn):
        t, fl, off, va, pa, fs, ms, al = struct.unpack_from('<IIQQQQQQ', d, phoff + i * phes)
        if t == 1: segs.append((va, off, fs))
        if t == 2: dyn = (off, fs)
    if not dyn or not segs:
        raise ValueError("missing dynamic or load segment")
    v2o = lambda v: next((v - va + o for va, o, f in segs if va <= v < va + f), None)
    tags = {}; needed = []
    for i in range(dyn[1] // 16):
        tag, val = struct.unpack_from('<qQ', d, dyn[0] + i * 16)
        if tag == 0: break  # DT_NULL also terminates the loader's dependency walk.
        if tag == 1: needed.append(val)
        else: tags[tag] = val
    strtab = v2o(tags[5]); symtab = v2o(tags[6])
    name = lambda o: d[strtab + o: d.index(b'\0', strtab + o)].decode('latin1')
    # Symbol count from the relocations' max symbol index plus the hash table.
    n = 0
    if 4 in tags: n = struct.unpack_from('<I', d, v2o(tags[4]) + 4)[0]
    else:
        if 0x6ffffef5 in tags:
            h = v2o(tags[0x6ffffef5]); nb, so, bs, _ = struct.unpack_from('<IIII', d, h)
            buckets = h + 16 + bs * 8; last = max(struct.unpack_from('<%dI' % nb, d, buckets))
            if last:
                chain = buckets + nb * 4
                while not struct.unpack_from('<I', d, chain + (last - so) * 4)[0] & 1: last += 1
                n = last + 1
            else: n = so
        else: raise ValueError("no DT_HASH or DT_GNU_HASH: the symbol count is unknown")
    if symtab is None or strtab is None or n > (len(d) - symtab) // 24:
        raise ValueError("invalid symbol table")
    und = []; defd = []; weak = set()
    for i in range(1, n):
        nm, info, oth, shndx, val, sz = struct.unpack_from('<IBBHQQ', d, symtab + i * 24)
        (und if shndx == 0 else defd).append(name(nm))
        if shndx == 0 and info >> 4 == 2: weak.add(name(nm))  # weak: the loader leaves it null when nothing provides it
    return [name(x) for x in needed], und, defd, weak


def main():
    # A release and the image have no native/ sources. Freeze the target loader tables.
    if sys.argv[1:] in (["--loader-tables", "mac"], ["--loader-tables", "linux"]):
        print(json.dumps(loader_tables(sys.argv[2] == "mac")))
        return
    for apk in sys.argv[1:]:
        print('==', apk.split('/')[-1])
        z = zipfile.ZipFile(apk)
        libs = {}
        for e in z.namelist():
            if e.startswith('lib/arm64-v8a/') and e.endswith('.so'):
                try: libs[e.split('/')[-1]] = parse(z.read(e))
                except Exception as ex: print('  UNREADABLE', e, ex)
        provided = set(s for v in libs.values() for s in v[2])
        allimp = collections.Counter()
        for k, (need, und, defd, weak) in sorted(libs.items()):
            ext = [u for u in und if u not in provided]
            print(f'  {k}: needs {[x for x in need if x not in libs]} imports {len(und)}, unresolved in APK {len(ext)}')
            allimp.update(ext)
        print('  total distinct external symbols:', len(allimp))
        print('  ', ' '.join(sorted(allimp)))


if __name__ == '__main__':
    main()
