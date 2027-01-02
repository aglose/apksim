#!/usr/bin/env python3
"""Fetches what the Swift libraries are built with: swift.org's toolchain for Linux, and the sources of the same release.

  swift/fetch.py DEST     unpacks into DEST what is not there: toolchain/ (3.2 GB), swift-src/ and string-processing/

Nothing of it is kept in this repository. $APKSIM_SWIFT_HOME names a folder that has some of the three already; the rest
goes to DEST. An archive is used only if its checksum is the one below. Needs only Python.
"""
import hashlib
import os
import pathlib
import platform
import shutil
import sys
import tarfile
import tempfile
import urllib.request

VERSION = "6.2.4"
TAG = f"swift-{VERSION}-RELEASE"
# The toolchain's archives for both kinds of machine that build: what follows "ubuntu24.04" in the name, and the SHA-256.
CPU = {"x86_64": ("", "15608c4fa0364ef906014343d81639cf58169e8a40de2b2d3503c3f35a8bb66d"),
       "aarch64": ("-aarch64", "420bcde2ee4b2a36e49524b15373d0cb24eb4b679103f8cc8349af8a768832b7")}
SUFFIX, TOOLCHAIN_SHA = CPU.get(platform.machine(), ("", ""))
# Shared inputs for test/Interpreter. The ctypes module is a pair of synthetic
# Swift compiler test headers, outside the individual test folders.
INTERPRETER_INPUTS = (
    *(f"test/Inputs/{name}.swift" for name in (
        "resilient_struct", "resilient_class", "resilient_enum", "resilient_global",
        "resilient_objc_class", "resilient_protocol", "fixed_layout_class", "Swiftskell",
        "polymorphic_builtins", "empty")),
    "test/Inputs/objc_direct.h",
    *(f"test/Inputs/clang-importer-sdk/platform/any/usr/include/{name}"
      for name in ("module.modulemap", "unions.h", "bitfields.h")),
)
# name: (address, SHA-256, a file that says it is there, what of the archive is unpacked)
PARTS = {
    "toolchain": (f"https://download.swift.org/swift-{VERSION}-release/ubuntu2404{SUFFIX}/{TAG}/{TAG}-ubuntu24.04{SUFFIX}.tar.gz",
                  TOOLCHAIN_SHA, "usr/bin/swift-frontend", ("usr/",)),
    "swift-src": (f"https://codeload.github.com/swiftlang/swift/tar.gz/refs/tags/{TAG}",
                  "3b29b8aecfd6f401a2f46b28947850a53ac1cda46e54380fbd6d391c4f718fad", "test/Inputs/resilient_struct.swift",
                  ("apinotes/", "stdlib/", "include/", "lib/Demangling/", "lib/Threading/", "utils/", "test/abi/", *(f"test/{n}/" for n in ("Interpreter", "stdlib", "Concurrency", "Casting")),
                   *INTERPRETER_INPUTS, "validation-test/Runtime/", "validation-test/stdlib/", "Runtimes/", "LICENSE.txt")),
    "string-processing": (f"https://codeload.github.com/swiftlang/swift-experimental-string-processing/tar.gz/refs/tags/{TAG}",
                          "b0ab328fe9f80f08b71ee6c5e81c7c3a001c5d924b207b5a16d8027815ba1998", "Sources/_RegexParser/Regex/Parse/Parse.swift",
                          ("Sources/", "LICENSE.txt")),
    # What foundation.py builds Foundation's Swift side from.
    "swift-foundation": (f"https://codeload.github.com/swiftlang/swift-foundation/tar.gz/refs/tags/{TAG}",
                         "74cab7e91cf083465720f9c82dc57b659ec744d1ceba5964a0fdc4a3134f4687", "Sources/FoundationEssentials/Data/Data.swift",
                         ("Sources/", "Tests/", "LICENSE.md", "NOTICE.txt")),
    "foundation-icu": (f"https://codeload.github.com/swiftlang/swift-foundation-icu/tar.gz/refs/tags/{TAG}",
                       "ab52bcc8638ec3a88c6931838fcf101e0153a7c67ac359c91a7038a939acce93", "icuSources/common/icu_packaged_data.cpp",
                       ("icuSources/", "LICENSE.md")),
    "swift-collections": ("https://codeload.github.com/apple/swift-collections/tar.gz/refs/tags/1.1.4",
                          "41f15c8768f726c0cd4f4b0c63eea7b241c11260b82c33f0b1f4bb8737cabe43", "Sources/OrderedCollections/OrderedSet/OrderedSet.swift",
                          ("Sources/", "LICENSE.txt")),
}
CORE = ("toolchain", "swift-src", "string-processing")


def fetch_part(name, to):
    url, want, probe, wanted = PARTS[name]
    if not want:
        sys.exit(f"swift/fetch.py: swift.org has no toolchain for {platform.machine()} Linux: build the Swift libraries "
                 "elsewhere (they do not depend on the machine that builds them)")
    to.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=to.parent) as t:
        archive, h = pathlib.Path(t) / "archive", hashlib.sha256()
        with urllib.request.urlopen(url, timeout=60) as r, archive.open("wb") as f:
            while block := r.read(1 << 20):
                h.update(block)
                f.write(block)
        if h.hexdigest() != want:
            sys.exit(f"swift/fetch.py: {url}: its SHA-256 is {h.hexdigest()}, not {want}")
        fresh = pathlib.Path(t) / "new"
        with tarfile.open(archive) as tar:
            members = []
            for m in tar:
                m.name = m.name.split("/", 1)[-1]
                if m.name.startswith(wanted):
                    if m.islnk():
                        m.linkname = m.linkname.split("/", 1)[-1]
                    members.append(m)
            tar.extractall(fresh, members, filter="tar")
        if to.exists():
            shutil.rmtree(to)
        fresh.rename(to)
    if not (to / probe).exists():
        sys.exit(f"swift/fetch.py: {url} has no {probe}")
    print(f"fetched {name} {VERSION} into {to}", flush=True)


def fetch(dest, names=CORE):
    """The folder of each part."""
    home, out = os.environ.get("APKSIM_SWIFT_HOME"), {}
    for name in names:
        places = [pathlib.Path(p) / name for p in (home, dest) if p]
        there = [p for p in places if (p / PARTS[name][2]).exists()]
        if not there:
            fetch_part(name, places[-1])
        out[name] = (there or places[-1:])[0].resolve()
    return out


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    fetch(pathlib.Path(sys.argv[1]))
