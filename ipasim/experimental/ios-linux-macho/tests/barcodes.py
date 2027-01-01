#!/usr/bin/env python3
"""Checks what finds barcodes and rectangles in pictures (frameworks/CoreImage/Scan*.c, QRCode.c, ReedSolomon.c).

Builds it for this machine, so it needs only a C compiler; damaged codes and random pictures go through address and undefined-behaviour
sanitizers. The codes were made by other
programs (fixtures/barcodes.txt); each is laid into pictures in many ways and must be read as what it is, with its corners in place.

    tests/barcodes.py [DAMAGED_CODES]
"""

import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
CODE = HERE.parent / "frameworks/CoreImage"

sources = [HERE / "barcodes.c", *sorted(CODE.glob("Scan*.c")), CODE / "QRCode.c", CODE / "ReedSolomon.c"]
wrong = 0
with tempfile.TemporaryDirectory() as build:
    for name, flags, damaged in (("read", ["-O2"], "0"),
                                 ("rubbish", ["-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all"], (sys.argv[1:] or ["4000"])[0])):
        tool = pathlib.Path(build) / name
        subprocess.run(["cc", *flags, "-Wall", "-Wno-parentheses", "-I", CODE, "-o", tool, *sources, "-lm"], check=True)
        wrong |= subprocess.run([tool, HERE / "fixtures/barcodes.txt", damaged]).returncode
sys.exit(1 if wrong else 0)
