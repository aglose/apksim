#!/usr/bin/env python3
"""Checks what the launcher's `maestro` case passes to scripts/maestro.py (apksim, its `maestro)` case): the state folder
always (--state-folder STATE), and the startup cache only when the install's AOT cache is its own (--startup-cache STATE).
A fake python3 on PATH records the arguments; no Maestro, adb or Java runs. Without a startup cache the run keeps its
translated classes with no --startup-cache (maestro-classes-check.py tests the run's side of that).
`python3 scripts/maestro-launcher-check.py [OTHER/apksim]`, about a second. The optional argument tests another launcher,
for a mutation that must fail."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
LAUNCHER = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "apksim"
bad = 0


def check(ok, what):
    global bad
    print(("ok   " if ok else "FAIL ") + what)
    bad += 0 if ok else 1


def launch(tmp, state, launcher):
    """Runs `maestro x.yaml` with the state folder given; returns the arguments the fake python3 was given, one per line."""
    bindir = tmp / "bin"
    bindir.mkdir(exist_ok=True)
    args = tmp / "args"
    fake = bindir / "python3"
    fake.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "' + str(args) + '"\n')
    fake.chmod(0o755)
    if args.exists():
        args.unlink()
    env = dict(os.environ, APKSIM_HOME=str(state), PATH=f"{bindir}{os.pathsep}{os.environ.get('PATH', '')}")
    env.pop("APKSIM_NOCACHE", None)
    subprocess.run([str(launcher), "maestro", "x.yaml"], env=env, cwd=str(tmp), capture_output=True, timeout=60)
    return args.read_text().splitlines() if args.exists() else None


def main():
    tmp = Path(tempfile.mkdtemp(prefix="apksim-maestro-launcher-")).resolve()
    try:
        # No startup cache in the state folder: the run gets its state folder and no startup cache.
        state = tmp / "state-plain"
        state.mkdir()
        got = launch(tmp, state, LAUNCHER)
        check(got is not None, "the launcher runs the maestro script")
        if got is not None:
            check("--state-folder" in got and got[got.index("--state-folder") + 1] == str(state),
                  "without an AOT cache, the state folder is passed")
            check("--startup-cache" not in got, "without an AOT cache, no --startup-cache is passed")
        # The install's own startup cache (app.aot.root names this install): the cache folder goes as --startup-cache too.
        state = tmp / "state-cache"
        state.mkdir()
        (state / "app.aot").write_bytes(b"")
        (state / "app.aot.root").write_text(str(ROOT) + "\n")
        got = launch(tmp, state, LAUNCHER)
        if got is not None:
            check("--startup-cache" in got and got[got.index("--startup-cache") + 1] == str(state),
                  "with this install's AOT cache, --startup-cache names the state folder")
            check("--state-folder" in got and got[got.index("--state-folder") + 1] == str(state),
                  "with this install's AOT cache, the state folder is still passed")
    finally:
        import shutil
        shutil.rmtree(tmp, ignore_errors=True)
    print("maestro-launcher-check: " + ("FAILED" if bad else "all passed"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
