#!/usr/bin/env python3
"""`apksim maestro` starts the app's process when the flow first needs it: a flow that begins with launchApp has one start
(no launcher activity drawn before it, which would use up what an app asks its backend for as it starts), and a flow with no
launchApp still sees the app (also when it begins with a gesture). Also a first screen with a running spinner, which
an adb instrumentation starts under since issue 1272 was fixed there. Needs grpcio, adb and Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-lazy-launch-check.py APK"""
import os, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    sys.exit(__doc__)
apk = str(Path(sys.argv[1]).resolve())
bad = 0


def check(ok, what):
    global bad
    print(("ok   " if ok else "FAIL ") + what)
    bad += 0 if ok else 1


def run(flow, env=None):
    p = subprocess.run([str(HERE.parent / "apksim"), "maestro", apk, str(HERE / flow)], capture_output=True, text=True, timeout=300,
                       env=dict(os.environ, **(env or {})))
    return p.returncode, (p.stdout + p.stderr)


rc, out = run("maestro-lazy-launch.yaml")
check(rc == 0, "a flow that begins with launchApp passes")
frames = out.count("[apksim] first-frame")
check(frames == 1, f"the app drew its first frame {frames} time(s), expected once")
rc, out = run("maestro-lazy-launch-nolaunch.yaml")
check(rc == 0, "a flow with no launchApp finds the app")
rc, out = run("maestro-lazy-launch-gesture.yaml")
check(rc == 0, "a flow with no launchApp that begins with a gesture finds the app")
rc, out = run("maestro-lazy-launch-link.yaml")
check(rc == 0 and out.count("[apksim] first-frame") == 1, "a flow that begins with openLink opens the link on one start")
# An indeterminate ProgressBar keeps the main thread drawing: the driver has to start all the same (LiveInstrumentation).
rc, out = run("maestro-lazy-launch.yaml", {"JAVA_TOOL_OPTIONS": "-Ddev.apksim.testapp.spinner=true"})
check(rc == 0, "a flow passes while the first screen has a spinner")
sys.exit(1 if bad else 0)
