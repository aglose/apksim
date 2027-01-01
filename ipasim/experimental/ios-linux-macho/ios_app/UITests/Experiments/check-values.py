#!/usr/bin/env python3
"""Compare every enumerator in the two local headers in our own client, compiled for arm64 twice on a Mac."""
import pathlib
import re
import subprocess
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SDK = HERE.parents[2] / "sdk"
names = []
for module in ("XCTest", "XCUIAutomation"):
    header = (SDK / "include" / module / (module + ".h")).read_text()
    for body in re.findall(r"typedef NS_(?:ENUM|OPTIONS)\([^)]*\)\s*\{([^}]*)\}", header):
        names.extend(re.findall(r"\bXC\w+", body))


def values(source, options):
    command = ["xcrun", "--sdk", "iphonesimulator", "clang", "-fno-caret-diagnostics", "-fobjc-arc", "-target", "arm64-apple-ios17.0-simulator",
               *options, "-S", "-emit-llvm", source.name, "-o", "-"]
    p = subprocess.run(command, cwd=source.parent, text=True, capture_output=True)
    if p.returncode:
        raise SystemExit("\n".join(x for x in p.stderr.splitlines() if x.startswith(source.name + ":")) or "probe did not compile")
    found = dict(re.findall(r"^@probe_(\w+) = .*?i64 (-?\d+),", p.stdout, re.M))
    assert set(found) == set(names), set(names) ^ set(found)
    return found


with tempfile.TemporaryDirectory() as folder:
    source = pathlib.Path(folder) / "numbers.m"
    source.write_text("#import <XCTest/XCTest.h>\n" + "".join(f"long long probe_{n} = (long long){n};\n" for n in sorted(names)))
    developer = subprocess.check_output(["xcode-select", "-p"], text=True).strip()
    reference = values(source, ["-fmodules", "-F" + developer + "/Platforms/iPhoneSimulator.platform/Developer/Library/Frameworks"])
    ours = values(source, ["-isysroot", SDK, "-isystem", SDK / "include"])
    differences = [f"{n}: {ours[n]} here, {reference[n]} in Xcode" for n in names if reference[n] != ours[n]]
    if differences:
        raise SystemExit("\n".join(differences))
    print(f"{len(reference)} enumerators agree")
