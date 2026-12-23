#!/usr/bin/env python3
"""Prints the lines scripts/gles.sh pins ANGLE with, for an Android emulator package (by hand, on a Mac, for a new pin).

Usage: gles-pin.py URL      e.g. https://dl.google.com/android/repository/emulator-darwin_aarch64-NNN.zip, which
                            https://dl.google.com/android/repository/repository2-3.xml names for each version

It reads the package's directory and ANGLE's two libraries by range (4 MB of 420), checks each against the package's
own CRC and Google's code signature, and keeps nothing. Before the lines go into gles.sh: `flutter-check.py --only
images,fonts` at least five times with APKSIM_GLES_DIR on that emulator's gles_angle (docs/internals/native.md
"Native EGL": newer ANGLE builds than the pinned one hang there)."""
import hashlib, pathlib, struct, subprocess, sys, tempfile, zlib

FOLDER = "emulator/lib64/gles_angle/"
TEAM = "EQHXZ8M8AV"  # Google LLC


def get(url, start, length=None):
    # curl: a python.org Python may have no root certificates.
    r = subprocess.run(["curl", "-fsS", "-r", f"{start}-{'' if length is None else start + length - 1}" if start >= 0 else str(start), url],
                       capture_output=True)
    if r.returncode or not r.stdout or (length and len(r.stdout) != length):
        sys.exit(f"gles-pin: {url}: {r.stderr.decode().strip() or 'the server sends no ranges'}")
    return r.stdout


def main(url):
    tail = get(url, -65557)
    end = tail.rfind(b"PK\5\6")
    count, size, at = struct.unpack("<HII", tail[end + 10:end + 20])
    directory, p = get(url, at, size), 0
    for _ in range(count):
        f = struct.unpack("<IHHHHHHIIIHHHHHII", directory[p:p + 46])
        method, crc, packed, length, offset = f[4], f[7], f[8], f[9], f[16]
        name = directory[p + 46:p + 46 + f[10]].decode()
        p += 46 + f[10] + f[11] + f[12]
        if name not in (FOLDER + "libEGL.dylib", FOLDER + "libGLESv2.dylib"):
            continue
        assert method == 8, f"{name} is not deflated"
        data_at = offset + 30 + sum(struct.unpack("<HH", get(url, offset, 30)[26:30]))
        data = zlib.decompress(get(url, data_at, packed), -15)
        assert zlib.crc32(data) == crc and len(data) == length, name
        with tempfile.TemporaryDirectory() as t:
            lib = pathlib.Path(t, name.split("/")[-1])
            lib.write_bytes(data)
            subprocess.run(["codesign", "--verify", "--strict", f'-R=anchor apple generic and certificate leaf[subject.OU] = "{TEAM}"', lib], check=True)
        print(lib.name, data_at, packed, length, f"{crc:08x}", hashlib.sha256(data).hexdigest())


if len(sys.argv) != 2 or sys.argv[1].startswith("-"):
    sys.exit(__doc__)
main(sys.argv[1])
