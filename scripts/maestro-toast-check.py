#!/usr/bin/env python3
"""Runs scripts/maestro-toast.yaml through `apksim maestro`: a flow asserts on the text of a Toast. Needs grpcio, adb and
Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-toast-check.py APK"""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    sys.exit(__doc__)
run = subprocess.run([str(HERE.parent / "apksim"), "maestro", str(Path(sys.argv[1]).resolve()), str(HERE / "maestro-toast.yaml")],
                     capture_output=True, text=True, timeout=300)
print(run.stdout[-1500:], run.stderr[-1500:])
ok = run.returncode == 0
print(("ok   " if ok else "FAIL ") + "the flow sees the Toast's text")
sys.exit(0 if ok else 1)
