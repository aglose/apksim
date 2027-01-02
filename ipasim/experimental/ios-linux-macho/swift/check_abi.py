#!/usr/bin/env python3
"""Compares what the built Swift libraries export with the lists of Apple's libraries that the Swift project keeps, and Combine with ours.

  swift/check_abi.py [-v] [LIBRARY...]     default: every built library that has a list; -v prints the accepted differences

The lists are test/abi in the release: a baseline of macOS for arm64, whose libraries are compiled from the same sources as
iOS's, and what was added or removed since. An app may import any of these names, so one that is missing fails the check,
unless swift/abi-accepted.txt has it with the reason. An entry there that is no longer missing fails too. A module written here has
its list beside its sources: swift/<Module>/names.txt says where that is from, and around.txt what other libraries have for it.
overlays/<Module>/names.txt is of the same form as around.txt.
"""
import importlib.util
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
LISTS = {"swiftCore": "stdlib", "swift_Concurrency": "concurrency", "swift_StringProcessing": "string-processing",
         "swiftSynchronization": "synchronization", "swiftObservation": "observation",
         "swift_Builtin_float": "builtin_float", "swiftRegexBuilder": "regex-builder", "swiftDistributed": "distributed"}


def own(library):
    return HERE / library / "names.txt"


def around():
    """{library: names} of the around.txt files and those of the overlays, where `= LIBRARY` is before its names."""
    out, library = {}, None
    for line in (x for p in [*sorted(HERE.glob("*/around.txt")), *sorted((HERE.parent / "overlays").glob("*/names.txt"))] for x in p.read_text().split("\n")):
        if line.startswith("= "):
            library = line[2:]
        elif line and not line.startswith("#"):
            out.setdefault(library, set()).add(line)
    return out


def built(build, library):
    """Of ours, a framework that has an Objective-C side is a library beside that (libswiftFoundation), one that has none is itself (Combine)."""
    names = (f"{library}.dylib", f"libswift{library}.dylib") if own(library).exists() else (f"lib{library}.dylib",)
    return next((build.LIB / n for n in names if (build.LIB / n).exists()), build.LIB / names[0])


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def expected(src, name):
    if own(name).exists():
        return {line for line in own(name).read_text().split("\n") if line and not line.startswith("#")}
    if name not in LISTS:
        return around()[name]
    folder, name = src / "test" / "abi", LISTS[name]
    names = set((folder / "Inputs/macOS/arm64" / name / "baseline").read_text().split())
    changes = (folder / "macOS/arm64" / f"{name}.swift").read_text()
    names |= set(re.findall(r"^Added: (\S+)", changes, re.M))
    return names - set(re.findall(r"^Removed: (\S+)", changes, re.M))


def accepted():
    """{library: [(pattern, reason, its line)]}: `= LIBRARY`, `# reason` lines, then names or /regular expressions/."""
    out, library, reason, fresh = {}, None, [], True
    for number, line in enumerate((HERE / "abi-accepted.txt").read_text().splitlines(), 1):
        line = line.strip()
        if line.startswith("= "):
            library, reason, fresh = line[2:], [], True
        elif line.startswith("#"):
            reason = [line[1:].strip()] if fresh else reason + [line[1:].strip()]
            fresh = False
        elif line:
            fresh = True
            pattern = line[1:-1] if len(line) > 2 and line[0] == line[-1] == "/" else re.escape(line)
            out.setdefault(library, []).append((re.compile(pattern), " ".join(reason), number, line))
    return out


def main():
    args = sys.argv[1:]
    verbose = "-v" in args
    build = load(HERE / "build.py", "swift_build")
    src = build.fetch.fetch(build.OUT / "from", ["swift-src"])["swift-src"]
    rules, bad = accepted(), 0
    libraries = [a for a in args if a != "-v"] or [n for n in [*LISTS, *(p.parent.name for p in sorted(HERE.glob("*/names.txt"))), *around()]
                                                    if built(build, n).exists()]
    if not libraries:
        sys.exit("swift/check_abi.py: no library is built: swift/build.py")
    for library in libraries:
        want = expected(src, library)
        out = subprocess.run([build.b.tool("llvm-nm"), "-gjU", built(build, library)], stdout=subprocess.PIPE, text=True, check=True).stdout
        missing = want - set(out.split())
        used, known = set(), {}
        for name in sorted(missing):
            for rule in rules.get(library, []):
                if rule[0].fullmatch(name):
                    used.add(rule[2])
                    known.setdefault(rule[1], []).append(name)
                    break
            else:
                print(f"MISSING {library}: {name}")
                bad += 1
        for rule in rules.get(library, []):
            if rule[2] not in used:
                print(f"STALE   abi-accepted.txt:{rule[2]}: {rule[3]} is not missing")
                bad += 1
        print(f"{library}: {len(want) - len(missing)} of {len(want)} symbols, {sum(map(len, known.values()))} accepted as missing")
        for reason, names in known.items() if verbose else ():
            print(f"  {reason}\n    " + "\n    ".join(names))
    sys.exit(bad and f"swift/check_abi.py: {bad} differences")


if __name__ == "__main__":
    main()
