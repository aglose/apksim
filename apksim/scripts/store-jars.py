#!/usr/bin/env python3
"""Rewrites the jars under each FOLDER with their entries uncompressed (package-release.sh).

A release is most of it jars. Deflated, they are noise to the archive around them; stored, xz sees the classes
themselves and the download is two fifths smaller. The installed jars are bigger, and a launch reads them as fast.
Entries keep their order, names, dates, attributes and bytes. A signed jar is refused: none ships, and its signature is
not ours to touch. Usage: store-jars.py FOLDER...
"""
import os
import re
import shutil
import sys
import zipfile

SIGNATURE = re.compile(r"META-INF/[^/]+\.(SF|RSA|DSA|EC)", re.I)


def store(path):
    """Returns how many bytes the jar grew by."""
    tmp = path + ".stored"
    try:
        with zipfile.ZipFile(path) as jar:
            entries = jar.infolist()
            if any(SIGNATURE.fullmatch(e.filename) for e in entries):
                sys.exit(f"store-jars.py: {path} is signed")
            if all(e.compress_type == zipfile.ZIP_STORED for e in entries):
                return 0
            with zipfile.ZipFile(tmp, "w", zipfile.ZIP_STORED) as out:
                out.comment = jar.comment
                for e in entries:
                    new = zipfile.ZipInfo(e.filename, e.date_time)
                    new.create_system, new.external_attr, new.comment = e.create_system, e.external_attr, e.comment
                    out.writestr(new, jar.read(e))  # read() checks the entry's CRC
        shutil.copymode(path, tmp)
        grown = os.path.getsize(tmp) - os.path.getsize(path)
        os.replace(tmp, path)
        return grown
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def main(folders):
    if not folders:
        sys.exit("usage: store-jars.py FOLDER...")
    jars = grown = 0
    for folder in folders:
        for parent, _, names in os.walk(folder):
            for name in names:
                path = os.path.join(parent, name)
                if name.endswith(".jar") and not os.path.islink(path):
                    jars, grown = jars + 1, grown + store(path)
    if not jars:
        sys.exit("store-jars.py: no jars in " + " ".join(folders))
    print(f"jars: {jars} stored uncompressed ({grown // 1000000} MB more on disk)")


if __name__ == "__main__":
    main(sys.argv[1:])
