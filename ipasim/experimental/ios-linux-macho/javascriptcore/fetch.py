#!/usr/bin/env python3
"""Fetches the sources of QuickJS-ng, a JavaScript engine under the MIT licence, which are not kept in this repository.

  javascriptcore/fetch.py DEST      unpacks what `build.py javascriptcore` needs (3 MB) into DEST, unless it is there already

$APKSIM_QUICKJS_TARBALL names a copy of the archive to use instead. Either is used only if the wanted files have the checksum below: that
is over their contents, as GitHub does not promise the same bytes for an archive that it makes on demand. Needs only Python.
"""
import hashlib
import io
import os
import pathlib
import shutil
import sys
import tarfile
import tempfile
import urllib.request

VERSION = "0.19.0"
URL = f"https://github.com/quickjs-ng/quickjs/archive/refs/tags/v{VERSION}.tar.gz"
SHA256 = "e85c3d683a40d522bf4c450fe6f774864cee0b5b9ac95a998a32614812021bcf"
SOURCES = ("quickjs.c", "libregexp.c", "libunicode.c", "dtoa.c")
WANTED = {*SOURCES, "LICENSE", "builtin-array-fromasync.h", "builtin-iterator-zip-keyed.h", "builtin-iterator-zip.h", "cutils.h", "dtoa.h",
          "libregexp-opcode.h", "libregexp.h", "libunicode-table.h", "libunicode.h", "list.h", "quickjs-atom.h", "quickjs-c-atomics.h",
          "quickjs-opcode.h", "quickjs.h"}


def digest(files):
    h = hashlib.sha256()
    for name in sorted(files):
        h.update(f"{name}\0{len(files[name])}\0".encode() + files[name])
    return h.hexdigest()


def fetch(dest):
    dest = pathlib.Path(dest)
    mark = dest / "VERSION"
    if mark.exists() and mark.read_text() == SHA256:
        return dest
    if dest.exists() and not mark.exists() and any(dest.iterdir()):
        sys.exit(f"javascriptcore/fetch.py: {dest} holds something else")
    local = os.environ.get("APKSIM_QUICKJS_TARBALL")
    try:
        with (open(local, "rb") if local else urllib.request.urlopen(URL, timeout=60)) as r:
            data = r.read()
    except OSError as e:
        sys.exit(f"javascriptcore/fetch.py: cannot get {local or URL}: {e}")
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
        for m in tar:
            name = m.name.split("/", 1)[-1]
            if m.isfile() and name in WANTED:
                files[name] = tar.extractfile(m).read()
    if (got := digest(files)) != SHA256:
        sys.exit(f"javascriptcore/fetch.py: {local or URL}: the SHA-256 of its files is {got}, not {SHA256}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as t:
        fresh = pathlib.Path(t) / "src"
        fresh.mkdir()
        for name, body in files.items():
            (fresh / name).write_bytes(body)
        (fresh / "VERSION").write_text(SHA256)
        if dest.exists():  # another version
            shutil.rmtree(dest)
        fresh.rename(dest)
    print(f"fetched QuickJS-ng {VERSION} into {dest}")
    return dest


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    fetch(sys.argv[1])
