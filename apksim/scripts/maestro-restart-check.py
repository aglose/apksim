#!/usr/bin/env python3
"""Runs scripts/maestro-restart.yaml through `apksim maestro`: the app restarts its own process with AlarmManager and exit,
and the flow must see the app's first screen again. With --engine art, also test a restart in the tap callback.
Needs Maestro 2.2.0 for ART, or grpcio, adb and Maestro for the default engine.
Usage: python3 scripts/maestro-restart-check.py [--engine art] APK"""
import argparse, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--engine", choices=["art"])
parser.add_argument("apk", type=Path)
args = parser.parse_args()
command = [str(HERE.parent / "apksim"), "maestro"]
flows = ["maestro-restart.yaml"]
if args.engine == "art":
    command += ["--engine", "art"]
    flows.append("maestro-restart-tap.yaml")
for flow in flows:
    run = subprocess.run([*command, str(args.apk.resolve()), str(HERE / flow)], capture_output=True, text=True, timeout=300)
    if run.returncode:
        print(run.stdout[-1500:], run.stderr[-1500:])
        sys.exit(f"FAIL {flow}")
    print(f"ok   {flow} reaches the first screen again after the app restarts itself")
