#!/usr/bin/env python3
"""Runs scripts/maestro-prop.yaml through `apksim maestro --prop`: the first launch of the app has the property in
Application.onCreate, and the second has what `adb shell setprop` set in between (issue 1627). maestro-link-check.py and
prop-check.py cover the halves of this in CI. Needs grpcio, adb and Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-prop-check.py APK"""
import re, subprocess, sys, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
NAME = "debug.apksim.launch"
SET = "http://127.0.0.1:8080/?a=1"
if len(sys.argv) != 2:
    sys.exit(__doc__)


def adb(*args):
    try:
        return subprocess.run(["adb", *args], capture_output=True, text=True, timeout=5).stdout.strip()
    except subprocess.TimeoutExpired:  # the app was stopped in the middle of it
        return ""


def devices():
    return {line.split("\t")[0] for line in adb("devices").splitlines() if line.endswith("\tdevice")}


before = devices()
run = subprocess.Popen([str(HERE.parent / "apksim"), "maestro", "--prop", NAME + "=first", str(Path(sys.argv[1]).resolve()),
                        str(HERE / "maestro-prop.yaml")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
seen = {}  # pid -> what the app read in Application.onCreate, and what getprop said then
end = time.time() + 240
while run.poll() is None and time.time() < end:
    time.sleep(0.5)
    for serial in devices() - before:
        pid = adb("-s", serial, "shell", "pidof", "dev.apksim.composeapp")
        log = re.findall(r"property: java=\[(.*?)\] native=\[(.*?)\]", adb("-s", serial, "logcat", "-d")) if pid and pid not in seen else []
        if log:
            seen[pid] = (*log[-1], adb("-s", serial, "shell", "getprop", NAME))
            if len(seen) == 1:
                adb("-s", serial, "shell", f"setprop {NAME} '{SET}'")
if run.poll() is None:
    run.terminate()
said = run.communicate(timeout=30)[0]
got = list(seen.values())
checks = ((run.returncode == 0, f"the flow passes: {run.returncode}"),
          (got[:1] == [("first",) * 3], f"the first launch reads what --prop gave: {got[:1]}"),
          (len(got) > 1 and set(got[1:]) == {(SET,) * 3}, f"each later launchApp's process reads what setprop set: {got[1:]}"))
for ok, what in checks:
    print(("ok   " if ok else "FAIL ") + what)
if not all(ok for ok, _ in checks):
    print(said[-3000:])
sys.exit(0 if all(ok for ok, _ in checks) else 1)
