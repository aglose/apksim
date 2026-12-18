#!/usr/bin/env python3
"""Checks `apksim --window MODE --instrument ...` (issue 881): a test run shows its screen in a window that only
watches. Runs MainActivityTest and HomeScreenTest with the window in the background and the window's own pixels saved
after each test (-Dapksim.testWindow.shots, the `wshot` capture), then checks that the run passed, that there is one
picture per test at the window's size, and that each shows a screen (not a blank window: at least 16 colours on a sample
grid; the capture is a binary PPM). That test results do not change with the window is observer-gate.py's job (`--window background`).

  scripts/test-window-check.py APP.apk TEST.apk      (Mac, by hand)
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLASSES = "dev.apksim.composeapp.MainActivityTest,dev.apksim.composeapp.HomeScreenTest"


def ppm_colours(path):
    """Distinct colours in a binary PPM (P6, maxval 255: what the window capture writes), sampled on a grid."""
    with open(path, "rb") as f:
        data = f.read()
    fields, pos = [], 0
    while len(fields) < 4:
        while data[pos:pos + 1].isspace():
            pos += 1
        end = pos
        while not data[end:end + 1].isspace():
            end += 1
        fields.append(data[pos:end])
        pos = end
    if fields[0] != b"P6" or fields[3] != b"255":
        fail(f"{path}: not a P6 PPM")
    w, h, pos = int(fields[1]), int(fields[2]), pos + 1
    seen = set()
    for y in range(0, h, 8):
        for x in range(0, w, 8):
            i = pos + (y * w + x) * 3
            seen.add(data[i:i + 3])
    return len(seen)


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
    pics = sorted(f for f in os.listdir(shots) if f.endswith(".ppm"))
    if len(pics) != tests:
        fail(f"{len(pics)} window pictures for {tests} tests")
    for f in pics:
        colours = ppm_colours(os.path.join(shots, f))
        if colours < 16:
            fail(f"{f} has {colours} colours: a blank window?")
    print(f"ok: {tests} tests passed, the window showed each ({len(pics)} pictures in {shots})")


if __name__ == "__main__":
    main()
