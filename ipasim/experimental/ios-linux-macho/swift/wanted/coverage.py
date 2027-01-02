#!/usr/bin/env python3
"""Compare imported names with the current build. An export proves binding only, not behavior."""
import argparse
import csv
import os
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
BUILD = Path(os.environ.get("APKSIM_IOS_BUILD", HERE.parents[1] / "build"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--missing", action="store_true", help="list each remaining import")
    args = parser.parse_args()
    files = [*sorted(BUILD.glob("ApksimKit*.dylib")), *sorted((BUILD / "swift/lib").glob("*.dylib"))]
    files += [p for p in [BUILD / "JavaScriptCore.dylib", BUILD / "Metal.dylib"] if p.exists()]
    if not (BUILD / "ApksimKit.dylib").exists():
        parser.error("run python3 build.py first")
    names = set(subprocess.check_output(["llvm-nm-18", "--defined-only", "--extern-only", "--just-symbol-name", *files],
                                        text=True).splitlines())
    print(f"{'Library':28} {'wanted':>7} {'bound':>7} {'missing':>7}")
    for tsv in sorted(HERE.glob("*.tsv")):
        if tsv.name.startswith("missing-"):
            continue
        with tsv.open() as source:
            wanted = {row["symbol"] for row in csv.DictReader(source, delimiter="\t")}
        missing = wanted - names
        print(f"{tsv.stem:28} {len(wanted):7} {len(wanted - missing):7} {len(missing):7}")
        if args.missing:
            for name in sorted(missing):
                print(" ", name)


if __name__ == "__main__":
    main()
