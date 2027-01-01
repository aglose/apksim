#!/usr/bin/env python3
"""Runs Combine's checks on Linux itself, without the runner: seconds in place of minutes while working on swift/Combine.

  tests/combine.py [-g] [--thread]     -g: a debug build; --thread: with the thread sanitizer

It compiles swift/Combine for this computer with the compiler of swift/fetch.py, and the files of apps/CheckCombine that need no
Objective-C. The app itself is the check of the arm64 library: tests/run.py CheckCombine.
"""
import importlib.util
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent.parent


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def main():
    args = sys.argv[1:]
    swift = load(HERE / "swift" / "build.py", "swift_build")
    compiler = swift.fetch.fetch(swift.OUT / "from", ["toolchain"])["toolchain"] / "usr" / "bin" / "swiftc"
    out = swift.OUT / "native"
    out.mkdir(parents=True, exist_ok=True)
    how = ["-Onone" if "-g" in args else "-O", "-wmo", "-suppress-warnings", *(["-sanitize=thread"] if "--thread" in args else [])]
    library, program = out / "libCombine.so", out / "check"
    # With library evolution, as the real one: the program then sees what an app sees.
    subprocess.run([compiler, *how, "-swift-version", "5", "-module-name", "Combine", "-enable-library-evolution", "-emit-module", "-emit-module-path",
                    out / "Combine.swiftmodule", "-emit-library", "-o", library, *sorted((HERE / "swift" / "Combine").glob("*.swift"))], check=True)
    app = [p for p in sorted((HERE / "apps" / "CheckCombine").glob("*.swift")) if p.name not in ("Bridges.swift",)]
    subprocess.run([compiler, *how, "-swift-version", "5", "-I", out, "-L", out, "-lCombine", "-Xlinker", "-rpath", "-Xlinker", out, "-o", program, *app],
                   check=True)
    text = subprocess.run([program], stdout=subprocess.PIPE, text=True, timeout=120)
    print(text.stdout, end="")
    last = text.stdout.splitlines()[-1:] or [""]
    sys.exit(0 if text.returncode == 0 and last[0].startswith("DONE") and last[0].endswith(", 0 failed") else f"tests/combine.py: failed (exit {text.returncode})")


if __name__ == "__main__":
    main()
