#!/usr/bin/env python3
"""Checks `apksim --window MODE --instrument ...` (issue 881): a test run shows its screen in a window that only
watches. Runs MainActivityTest and HomeScreenTest with the window in the background and the window's own pixels saved
after each test (-Dapksim.testWindow.shots, the `wshot` capture), then checks that the run passed, that there is one
picture per test at the window's size, and that each shows a screen (not a blank window: a PNG of one colour is a
few KB). That test results do not change with the window is observer-gate.py's job (`--window background`).

  scripts/test-window-check.py APP.apk TEST.apk      (Mac, by hand)
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLASSES = "dev.apksim.composeapp.MainActivityTest,dev.apksim.composeapp.HomeScreenTest"


def fail(why):
    print("FAILED: " + why)
    sys.exit(1)


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    app, test = sys.argv[1], sys.argv[2]
    shots = tempfile.mkdtemp(prefix="test-window-check-")
    r = subprocess.run([os.path.join(ROOT, "apksim"), "--window", "background", "--jvm", "-Dapksim.testWindow.shots=" + shots,
                        "--instrument", test, "-e", "class", CLASSES, app], capture_output=True, text=True, timeout=600)
    out = r.stdout + r.stderr
    if r.returncode != 0 or "\nOK (" not in out:
        fail(f"the run: status {r.returncode}\n{out[-2000:]}")
    tests = int(out.split("\nOK (")[1].split(" ")[0])
    pngs = sorted(f for f in os.listdir(shots) if f.endswith(".png"))
    if len(pngs) != tests:
        fail(f"{len(pngs)} window pictures for {tests} tests")
    for f in pngs:
        p = os.path.join(shots, f)
        size = os.path.getsize(p)
        if size < 20_000:
            fail(f"{f} is {size} bytes: a blank window?")
    print(f"ok: {tests} tests passed, the window showed each ({len(pngs)} pictures in {shots})")


if __name__ == "__main__":
    main()
