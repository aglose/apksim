#!/usr/bin/env python3
"""Fetches the parts of the open-source Swift project that the overlays are built from. They are not kept in this repository.

  overlays/fetch.py DEST      unpacks what overlays/build.py needs of older releases (3 MB) into DEST/<version>, unless it is there already

Swift had the sources of Apple's overlays (what `import UIKit` adds to the Objective-C framework) until 5.4, the last ones of all
frameworks in 5.2, and the notes that give Objective-C methods their Swift names until 4.0. All are under the Apache License 2.0 with
the Runtime Library Exception; LICENSE.txt of each release is unpacked beside them. $APKSIM_SWIFT_SOURCES names a folder with copies
of the releases, as archives (`swift-5.4.3-RELEASE.tar.gz`) or unpacked (`swift-5.4.3-RELEASE/`), to use instead of the network.
What is used is checked file by file: SHA256 is that of all names and contents. Needs only Python.
"""
import hashlib
import os
import pathlib
import shutil
import sys
import tarfile
import tempfile
import urllib.request

URL = "https://codeload.github.com/swiftlang/swift/tar.gz/refs/tags/swift-{}-RELEASE"
RELEASES = {
    "4.0": (["apinotes/*.apinotes"], "eac723e69183bc86dd71a08135ab31f5cb25fa656f6b6fd7fe293b76019a6d19"),
    "5.2.5": (["stdlib/public/Darwin/*/*"], "cc8c6a19d3f572d73e54da3d6b0d7b5b74ef0d19fed4b42bb74e11151608e7de"),
    "5.4.3": (["stdlib/public/Darwin/*/*", "stdlib/public/SwiftShims/*"],
              "2a364fc1ce895c90c3e86037509140c9fd92cd160538639b4036e09ecb86fce6"),
}


def wanted(path, patterns):
    p = pathlib.PurePosixPath(path)
    return path == "LICENSE.txt" or any(p.match(w) and len(p.parts) == len(pathlib.PurePosixPath(w).parts) for w in patterns)


def digest(folder):
    h = hashlib.sha256()
    for p in sorted(p for p in folder.rglob("*") if p.is_file()):
        h.update(f"{p.relative_to(folder)}\0{p.stat().st_size}\0".encode() + p.read_bytes())
    return h.hexdigest()


def unpack(archive, patterns, dest):
    with tarfile.open(archive, "r:gz") as tar:
        for m in tar:
            path = m.name.split("/", 1)[-1]
            if m.isfile() and ".." not in path.split("/") and wanted(path, patterns):
                (dest / path).parent.mkdir(parents=True, exist_ok=True)
                with tar.extractfile(m) as f, (dest / path).open("wb") as out:
                    shutil.copyfileobj(f, out)


def fetch(dest, only=None):
    dest = pathlib.Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    for version, (patterns, want) in RELEASES.items():
        out, name = dest / version, f"swift-{version}-RELEASE"
        have = dest / f"{version}.sha256"
        if only and version not in only or out.is_dir() and have.is_file() and have.read_text() == want:
            continue
        local = os.environ.get("APKSIM_SWIFT_SOURCES")
        with tempfile.TemporaryDirectory(dir=dest) as t:
            fresh, archive = pathlib.Path(t) / "src", pathlib.Path(t) / "archive"
            fresh.mkdir()
            tree = pathlib.Path(local or t) / name
            if local and tree.is_dir():
                for w in [*patterns, "LICENSE.txt"]:
                    for p in tree.glob(w):
                        if p.is_file():
                            (fresh / p.relative_to(tree)).parent.mkdir(parents=True, exist_ok=True)
                            shutil.copyfile(p, fresh / p.relative_to(tree))
            else:
                try:
                    source = open(f"{tree}.tar.gz", "rb") if local else urllib.request.urlopen(URL.format(version), timeout=60)
                    with source as r, archive.open("wb") as f:
                        shutil.copyfileobj(r, f)
                    unpack(archive, patterns, fresh)
                except (OSError, tarfile.TarError) as e:
                    sys.exit(f"overlays/fetch.py: cannot get {name}: {e}")
            got = digest(fresh)
            if got != want:
                sys.exit(f"overlays/fetch.py: the SHA-256 of what is used of {name} is {got}, not {want}")
            shutil.rmtree(out, ignore_errors=True)
            fresh.rename(out)
        (dest / f"{version}.sha256").write_text(want)
        print(f"fetched {name} into {out}")
    return dest


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    fetch(sys.argv[1])
