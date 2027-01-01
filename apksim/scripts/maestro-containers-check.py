#!/usr/bin/env python3
"""Runs scripts/maestro-containers.yaml through `apksim maestro`: the flow finds a layout that is not important for
accessibility, besides the label inside it. Needs grpcio, adb and Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-containers-check.py APK"""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    sys.exit(__doc__)
run = subprocess.run([str(HERE.parent / "apksim"), "maestro", str(Path(sys.argv[1]).resolve()), str(HERE / "maestro-containers.yaml")],
                     capture_output=True, text=True, timeout=300)
print(run.stdout[-1500:], run.stderr[-1500:])
ok = run.returncode == 0
print(("ok   " if ok else "FAIL ") + "the flow finds the layout around the label")
sys.exit(0 if ok else 1)
