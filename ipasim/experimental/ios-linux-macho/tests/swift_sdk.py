#!/usr/bin/env python3
"""Checks the SDK's headers as Swift sees them: `tests/swift_sdk.py [NAME...]`, needs swift/build.py's toolchain and libraries.

Builds the overlays when their sources have changed, then type-checks (nothing here runs, and the frameworks need not be built):
  - a file for each module of sdk/include/module.modulemap with nothing but its import;
  - tests/swift/*.swift, code as it is in ordinary UIKit apps, with the names that Apple's documentation gives; and in each of its
    lines that ends in `// error: TEXT` the compiler has to find that error, as with a wrong nullability it would find none.
And no pointer of a framework's header may lack its nullability: it would be a `!` type in Swift, and an overlay's symbols, whose names
hold the types, would have other names than Apple's. NAME: only these modules or files (without .swift).
"""
import concurrent.futures
import os
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import build  # noqa: E402

b = build.load(HERE / "swift" / "build.py")
overlays = build.load(HERE / "overlays" / "build.py")
SDK = HERE / "sdk" / "include"
MAP = SDK / "module.modulemap"
JOBS = int(os.environ.get("JOBS", 2))


def check(swift, name, text=None):
    """The errors and warnings of one file, or of a text."""
    file = HERE / "tests" / "swift" / f"{name}.swift" if text is None else b.GEN / "imports" / f"{name}.swift"
    if text is not None:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
    source = file.read_text()
    flags = ["-parse-as-library"] if re.search(r"^@main\b", source, re.M) else []
    r = subprocess.run([str(c) for c in (
        swift.tools / "bin" / "swift-frontend", "-frontend", "-typecheck", "-module-name", "Check", "-target", b.TARGET, "-enable-objc-interop",
        "-swift-version", "5", *swift.where(), "-I", b.MODULES, "-I", b.OUT / "client", "-I", swift.shims,
        "-diagnostic-style", "llvm", *flags, file)], capture_output=True, text=True)
    lines = enumerate(source.splitlines(), 1)
    expected = {i: m[1] for i, line in lines if (m := re.search(r"// error: (.+)$", line))}
    bad, warnings = [], []
    for path, line, kind, said in re.findall(r"^(\S+?):(\d+):\d+: (error|warning): (.*)$", r.stdout + r.stderr, re.M):
        if kind == "error" and path == str(file) and expected.get(int(line), "\0") in said:
            del expected[int(line)]
        else:
            (bad if kind == "error" else warnings).append(f"{os.path.relpath(path, HERE)}:{line}: {said}")
    bad += [f"{file.relative_to(HERE)}:{line}: no error `{text}`" for line, text in expected.items()]
    if r.returncode and not bad and "error:" not in r.stdout + r.stderr:
        bad.append(f"{name}: the compiler ended with {r.returncode}: {(r.stdout + r.stderr)[-500:]}")
    return bad, sorted(set(warnings))


def without_nullability(swift, modules):
    text = "".join(f"#import <{n}/{n}.h>\n" for n in modules)
    r = subprocess.run([swift.tools / "bin" / "clang", "-target", b.TARGET, "-fsyntax-only", "-fobjc-arc", "-fblocks", "-nostdlibinc", "-I", SDK, "-x",
                        "objective-c", "-Wno-everything", "-Wnullability-completeness", "-"], input=text, capture_output=True, text=True)
    said = [m.replace(f"{HERE}/", "") for m in re.findall(r"^\S+: (?:warning|error): .*$", r.stderr, re.M)]
    return [m for m in said if "/objc/NSObject.h:" not in m]  # says nothing of nil on purpose, and API notes do for Swift


def main():
    text = MAP.read_text()
    modules = re.findall(r"^module (\w+) ", text, re.M)
    umbrellas = re.findall(r"^module (\w+) \[system\] \{ umbrella", text, re.M)
    modules += [n for n in overlays.config.MODULES if n not in modules and n != "_Concurrency"]
    files = sorted(p.stem for p in (HERE / "tests" / "swift").glob("*.swift"))
    if only := set(sys.argv[1:]):
        if unknown := only - {*modules, *files}:
            sys.exit(f"tests/swift_sdk.py: no module or file {', '.join(sorted(unknown))}")
        modules, files = [n for n in modules if n in only], [n for n in files if n in only]
    swift = b.Build()
    made = overlays.Overlays(swift)
    for n in overlays.config.MODULES:
        made.library(n)
    failed = without_nullability(swift, umbrellas) if not only else []
    for line in failed:
        print(line)
    with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
        work = {n: pool.submit(check, swift, n, f"import {n}\n") for n in modules} | {f"{n}.swift": pool.submit(check, swift, n) for n in files}
        for name, f in work.items():
            bad, warnings = f.result()
            for line in bad:
                print(f"{name}: error: {line}")
            for line in warnings:
                print(f"{name}: warning: {line}")
            failed += bad or (warnings if name in modules else [])
    lines = sum(len((HERE / "tests" / "swift" / f"{n}.swift").read_text().splitlines()) for n in files)
    print(f"{len(modules)} modules imported and {len(files)} files with {lines} lines type-checked: {len(failed)} errors")
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()
