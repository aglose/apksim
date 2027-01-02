#!/usr/bin/env python3
"""Fetches the sources of LLVM's libc++ and libc++abi from Ubuntu's source package, which is not kept in this repository.

  cxx/fetch.py DEST      unpacks what `build.py cxx` needs (14 MB) into DEST, unless it is there already

The archive is 155 MB; $APKSIM_LLVM_TARBALL names a copy of it to use instead. Either is used only if its checksum is the
one below (that of llvm-toolchain-18_18.1.3-1.dsc). Needs only Python.
"""
import hashlib
import http.client
import os
import pathlib
import shutil
import sys
import tarfile
import tempfile
import urllib.request

VERSION = "18.1.3"
NAME = f"llvm-toolchain-18_{VERSION}.orig.tar.xz"
SHA256 = "ddf2448d682adbfb4a57aa7ac45219cc00aef6ae9ce2fabd8598fa1cc97d26c4"
# The main archive can refuse Python's client and Launchpad can be unavailable at the same time.
# Try independent copies of the same source package. All must match the digest above.
POOL = "/ubuntu/pool/main/l/llvm-toolchain-18/"
MIRRORS = ["https://azure.archive.ubuntu.com" + POOL, "https://mirrors.edge.kernel.org" + POOL,
           "https://archive.ubuntu.com" + POOL, "https://launchpad.net/ubuntu/+archive/primary/+files/",
           "https://old-releases.ubuntu.com" + POOL]
WANTED = ("libcxx/include/", "libcxx/src/", "libcxx/lib/abi/arm64-apple", "libcxx/LICENSE.TXT", "libcxxabi/include/", "libcxxabi/src/",
          "libunwind/include/")


def checked(stream, out):
    h = hashlib.sha256()
    while block := stream.read(1 << 20):
        h.update(block)
        out.write(block)
    out.flush()
    return h.hexdigest()


def fetch(dest):
    dest = pathlib.Path(dest)
    mark = dest / "VERSION"
    if mark.exists() and mark.read_text() == SHA256:
        return dest
    if dest.exists() and not mark.exists() and any(dest.iterdir()):
        sys.exit(f"cxx/fetch.py: {dest} holds something else")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as t:
        tarball, fresh = pathlib.Path(t) / NAME, pathlib.Path(t) / "src"
        local, why = os.environ.get("APKSIM_LLVM_TARBALL"), []
        for url in [local] if local else MIRRORS:
            try:
                with (open(url, "rb") if local else urllib.request.urlopen(url + NAME, timeout=60)) as r, tarball.open("wb") as f:
                    got = checked(r, f)
            except (OSError, http.client.HTTPException) as e:
                why.append(f"{url}: {e}")
                continue
            if got == SHA256:
                break
            why.append(f"{url}: its SHA-256 is {got}, not {SHA256}")
        else:
            sys.exit(f"cxx/fetch.py: cannot get {NAME}:\n  " + "\n  ".join(why))
        with tarfile.open(tarball, "r:xz") as tar:
            for m in tar:
                path = m.name.split("/", 1)[-1]
                if m.isfile() and path.startswith(WANTED) and ".." not in path.split("/"):
                    to = fresh / path
                    to.parent.mkdir(parents=True, exist_ok=True)
                    with tar.extractfile(m) as f, to.open("wb") as out:
                        shutil.copyfileobj(f, out)
        (fresh / "VERSION").write_text(SHA256)
        if dest.exists():  # another version
            shutil.rmtree(dest)
        fresh.rename(dest)
    print(f"fetched libc++ {VERSION} into {dest}")
    return dest


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    fetch(sys.argv[1])
