#!/usr/bin/env python3
"""Runs scripts/maestro-prop.yaml through `apksim maestro --prop`: the first launch of the app has the property in
Application.onCreate, and the second has what `adb shell setprop` set in between (issue 1627). maestro-link-check.py and
prop-check.py cover the halves of this in CI. Needs grpcio, adb and Maestro as `apksim maestro` does; by hand, on a Mac.
Usage: python3 scripts/maestro-prop-check.py APK"""
import os, re, subprocess, sys, tempfile, time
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


# Use only this run's stable adb transport, even if other tests connect a device during this flow.
launcher = str(HERE.parent / "apksim")
with tempfile.TemporaryDirectory(prefix="maestro-prop-check-") as tmp:
    env = dict(os.environ, APKSIM_CONFIG_DIR=tmp)
    env.pop("APKSIM_NO_DEFAULTS", None)
    subprocess.run([launcher, "config", "set", "--prop", NAME + "=saved", "--prop", "debug.saved=from config"], env=env, check=True)
    path = Path(tmp) / "run.log"
    with path.open("w") as out:
        run = subprocess.Popen([launcher, "maestro", "--prop", NAME + "=first", str(Path(sys.argv[1]).resolve()),
                                str(HERE / "maestro-prop.yaml")], env=env, stdout=out, stderr=subprocess.STDOUT)
    seen = {}  # pid -> what the app read in Application.onCreate, and what getprop said then
    end = time.time() + 240
    try:
        while run.poll() is None and time.time() < end:
            time.sleep(.5)
            match = re.search(r"^Maestro: adb -s (localhost:[0-9]+)$", path.read_text(errors="replace"), re.M)
            if not match:
                continue
            serial = match[1]
            pid = adb("-s", serial, "shell", "pidof", "dev.apksim.composeapp")
            if not pid.isdigit() or pid in seen:
                continue
            log = re.findall(r"property: java=\[(.*?)\] native=\[(.*?)\]", adb("-s", serial, "logcat", "-d"))
            if log:
                seen[pid] = (*log[-1], adb("-s", serial, "shell", "getprop", NAME),
                             adb("-s", serial, "shell", "getprop", "debug.saved"))
                if len(seen) == 1:
                    adb("-s", serial, "shell", f"setprop {NAME} '{SET}'")
    finally:
        if run.poll() is None:
            run.terminate()
        run.wait(timeout=30)
    said = path.read_text(errors="replace")
got = list(seen.values())
checks = ((run.returncode == 0, f"the flow passes: {run.returncode}"),
          (got[:1] == [("first",) * 3 + ("from config",)], f"the first launch reads what --prop gave: {got[:1]}"),
          (len(got) > 1 and set(got[1:]) == {(SET,) * 3 + ("from config",)}, f"each later launchApp's process reads what setprop set: {got[1:]}"))
for ok, what in checks:
    print(("ok   " if ok else "FAIL ") + what)
if not all(ok for ok, _ in checks):
    print(said[-3000:])
sys.exit(0 if all(ok for ok, _ in checks) else 1)
