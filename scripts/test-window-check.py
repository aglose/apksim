#!/usr/bin/env python3
"""Checks `apksim --window MODE --instrument ...` (issue 881): a test run shows its screen in a window that only
watches. Runs MainActivityTest and HomeScreenTest with the window in the background and the window's own pixels saved
after each test (-Dapksim.testWindow.shots: DIR/Class#method.ppm, the `wshot` capture, a binary PPM), then checks that
the run passed, that there is one picture per test, that each shows a screen (not a blank window: at least 16 colours
on a sample grid), and that the window follows the run: tests that end on different screens (Home, Trips) leave
different pictures, and most pictures differ (a window frozen on its first frame fails). Then two short runs check that
only a typed --window opens it: not a saved `--window` option (defaults.conf), even with `-e NAME --window` (an
argument's value) typed. That test results and draws do not change with the window is observer-gate.py's job (`--window
background`) and WindowDrawTest's.

  scripts/test-window-check.py APP.apk TEST.apk      (Mac, by hand)
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLASSES = "dev.apksim.composeapp.MainActivityTest,dev.apksim.composeapp.HomeScreenTest"
# Tests that end on different screens: their pictures must differ.
DIFFERENT = [("dev.apksim.composeapp.MainActivityTest#fabCountsClicks", "dev.apksim.composeapp.MainActivityTest#tripsTabShowsNoteField")]
SHORT = "dev.apksim.composeapp.WindowDrawTest#aScrollerDrivenMoveRunsToItsEnd"


def ppm_samples(path):
    """A binary PPM's (P6, maxval 255: what the window capture writes) pixels on an 8-pixel grid, in order."""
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
    return [data[pos + (y * w + x) * 3:pos + (y * w + x) * 3 + 3] for y in range(0, h, 8) for x in range(0, w, 8)]


def fail(why):
    print("FAILED: " + why)
    sys.exit(1)


def run(args, env=None):
    """An --instrument run of the test app with ARGS before its APKs and the window's pictures saved: (output, pictures)."""
    shots = tempfile.mkdtemp(prefix="test-window-check-")
    r = subprocess.run([os.path.join(ROOT, "apksim")] + args[0] + ["--jvm", "-Dapksim.testWindow.shots=" + shots,
                        "--instrument", args[1]] + args[2] + [args[3]], capture_output=True, text=True, timeout=600,
                       env=env)
    out = r.stdout + r.stderr
    if r.returncode != 0 or "\nOK (" not in out:
        fail(f"the run {args[0] + args[2]}: status {r.returncode}\n{out[-2000:]}")
    return out, shots


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    app, test = sys.argv[1], sys.argv[2]
    out, shots = run([["--window", "background"], test, ["-e", "class", CLASSES], app])
    tests = int(out.split("\nOK (")[1].split(" ")[0])
    pics = sorted(f for f in os.listdir(shots) if f.endswith(".ppm"))
    if len(pics) != tests:
        fail(f"{len(pics)} window pictures for {tests} tests")
    samples = {f[:-4]: ppm_samples(os.path.join(shots, f)) for f in pics}
    for name, px in samples.items():
        if len(set(px)) < 16:
            fail(f"{name} has {len(set(px))} colours: a blank window?")
    for a, b in DIFFERENT:
        if a not in samples or b not in samples:
            fail(f"no picture for {a} or {b}")
        if samples[a] == samples[b]:
            fail(f"{a} and {b} end on different screens but left the same picture: the window did not follow the run")
    distinct = len({bytes(b"".join(px)) for px in samples.values()})
    if distinct * 2 < len(samples):
        fail(f"only {distinct} different pictures for {len(samples)} tests: a frozen window?")
    print(f"ok: {tests} tests passed, the window showed each ({distinct} different pictures in {shots})")

    # Only a typed --window opens it: not a saved option, nor a saved one with `--window` typed as an argument's value.
    conf = tempfile.mkdtemp(prefix="test-window-conf-")
    with open(os.path.join(conf, "defaults.conf"), "w") as f:
        f.write("--window background\n")
    env = dict(os.environ, APKSIM_CONFIG_DIR=conf)
    for extra, what in (([], "a saved --window (defaults.conf)"), (["-e", "note", "--window"], "`-e note --window` (a value)")):
        _, shots = run([[], test, ["-e", "class", SHORT] + extra, app], env=env)
        if os.listdir(shots):
            fail(what + " opened the test window")
    print("ok: neither an argument's value nor a saved option opens the window")


if __name__ == "__main__":
    main()
