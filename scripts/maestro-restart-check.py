#!/usr/bin/env python3
"""Runs scripts/maestro-restart.yaml through `apksim maestro`: the app restarts its own process with AlarmManager and exit,
and the flow must see the app's first screen again. Needs grpcio, adb and Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-restart-check.py APK"""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    sys.exit(__doc__)
run = subprocess.run([str(HERE.parent / "apksim"), "maestro", str(Path(sys.argv[1]).resolve()), str(HERE / "maestro-restart.yaml")],
                     capture_output=True, text=True, timeout=300)
print(run.stdout[-1500:], run.stderr[-1500:])
ok = run.returncode == 0
print(("ok   " if ok else "FAIL ") + "the flow reaches the first screen again after the app restarts itself")
sys.exit(0 if ok else 1)
