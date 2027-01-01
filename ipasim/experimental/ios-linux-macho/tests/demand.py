#!/usr/bin/env python3
"""Checks swift/demand.py: `tests/demand.py [APP.ipa...]`, by default with the two fixtures that Xcode built. Needs llvm-objdump.

The imports it reads (name, library, weak) are those that llvm-objdump reads, for both forms of fixups; and damaged copies of the
files end in `Damaged` or in a shorter list, in time.
"""
import pathlib
import random
import re
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE / "swift"))
import demand  # noqa: E402

LLVM = pathlib.Path("/usr/lib/llvm-18/bin/llvm-objdump")
OBJDUMP = str(LLVM if LLVM.exists() else "llvm-objdump")


def objdump(path, *flags):
    return subprocess.run([OBJDUMP, "--macho", "--arch=arm64", *flags, path], capture_output=True, text=True, check=True).stdout


def reference(path):
    """{(name, library's short name): weak}, None for weak where llvm-objdump does not tell (lazy bindings)."""
    found = {}
    chained = re.findall(r"dyld chained import\[\d+\]\n\s+lib_ordinal = -?\d+ \((.*)\)\n\s+weak_import = (\d)\n\s+name_offset = \d+ \((.*)\)",
                         objdump(path, "--chained-fixups"))
    for lib, weak, name in chained:
        found[name, lib] = found.get((name, lib), True) and weak == "1"
    for flag in ("--bind", "--lazy-bind"):
        for line in objdump(path, flag).splitlines():
            m = re.match(r"\S+\s+\S+\s+0x[0-9A-F]+\s+(?:pointer\s+-?\d+\s+)?(\S.*?)\s+(\S+)( \(weak_import\))?$", line)
            if m:
                key = m[2], m[1]
                if flag == "--lazy-bind":
                    found.setdefault(key, None)
                else:
                    found[key] = found.get(key, True) and bool(m[3])
    return found


def main():
    paths = [pathlib.Path(p) for p in sys.argv[1:]] or sorted((HERE / "fixtures").glob("*.ipa"))
    files = [(p, name, data) for p in paths for name, data in demand.App(p).read()]
    if not files:
        sys.exit("no Mach-O files")
    wrong = 0
    with tempfile.TemporaryDirectory() as tmp:
        for p, name, data in files:
            f = pathlib.Path(tmp) / "macho"
            f.write_bytes(data)
            m = demand.MachO(data)
            weak_library = {lib for lib, weak in m.libs if weak}
            mine = {s: w for (s, lib), w in m.imports.items() if lib not in weak_library}
            theirs = {s: w for (s, lib), w in reference(f).items()}
            names = {s for s, _ in m.imports}
            if names != set(theirs) or any(theirs[s] not in (w, None) for s, w in mine.items()):
                wrong += 1
                print(f"FAIL {p.name} {name}: {sorted(names ^ set(theirs))[:6]} {[s for s, w in mine.items() if theirs.get(s) not in (w, None)][:6]}")
            else:
                print(f"ok   {p.name} {name}: {len(names)} imports, {len(m.sent)} selectors sent, {len(m.defined)} defined")
    r = random.Random(5)
    smallest = min(files, key=lambda f: len(f[2]))[2]
    slowest, refused = 0, 0
    for i in range(400):
        data = bytearray(smallest[:r.randrange(len(smallest))] if i % 4 == 0 else smallest)
        for _ in range(r.choice((1, 4, 30))):
            if data:
                data[r.randrange(min(len(data), 4096)) if r.random() < 0.7 else r.randrange(len(data))] = r.randrange(256)
        start = time.time()
        try:
            demand.MachO(bytes(data))
        except demand.Damaged:
            refused += 1
        slowest = max(slowest, time.time() - start)
    print(f"400 damaged files: {refused} refused, none slower than {slowest:.2f} s")
    if slowest > 10:
        wrong += 1
    sys.exit(1 if wrong else 0)


if __name__ == "__main__":
    main()
