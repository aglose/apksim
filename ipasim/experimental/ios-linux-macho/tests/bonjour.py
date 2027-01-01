#!/usr/bin/env python3
"""Checks the services of runtime/bonjour.c between processes: one rewrites its record all the time, and those that look never miss it.

Built for this machine with address and undefined-behaviour sanitizers: needs a C compiler and Python.

  tests/bonjour.py [SECONDS]
"""
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent


def main():
    with tempfile.TemporaryDirectory() as t:
        exe = pathlib.Path(t) / "check"
        cc = os.environ.get("CC") or ("clang" if subprocess.run(["which", "clang"], stdout=subprocess.DEVNULL).returncode == 0 else "cc")
        subprocess.run([cc, "-g", "-O1", "-std=gnu11", "-Wall", "-Wextra", "-D_GNU_SOURCE", "-fsanitize=address,undefined", "-fno-sanitize-recover=undefined",
                        "-I", HERE.parent / "runtime", HERE / "bonjour_check.c", HERE.parent / "runtime/bonjour.c", "-o", exe, "-lpthread"], check=True)
        r = subprocess.run([exe, t, "3", sys.argv[1] if len(sys.argv) > 1 else "3"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        text = r.stdout.strip()
    ok = r.returncode == 0 and text == "ok"
    print("bonjour check:", "ok" if ok else f"exit {r.returncode}: {text[-1500:]}")
    sys.exit(not ok)


main()
