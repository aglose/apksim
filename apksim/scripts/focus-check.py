#!/usr/bin/env python3
"""Checks that an arrow or Tab moves the focus between Views (issue 1221), on testapks/focus-fixture: a grid of three
rows of three focusable Views, of which only cell12 handles a key, the up arrow. On a device ViewRootImpl moves the focus
when no view takes the key, and only then.
A phone starts in touch mode, so its first key only gives the first cell the focus; a TV starts with it focused.

    scripts/focus-check.py        both devices, on this checkout; exits 1 if any check fails"""
import argparse
from pathlib import Path
import re
import subprocess
import sys
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--engine", choices=("apksim", "art"), default="apksim")
engine = parser.parse_args().engine

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/focus-fixture/focus-fixture.apk"
MOVES = [("DPAD_RIGHT", "focus cell01"), ("DPAD_RIGHT", "focus cell02"), ("DPAD_RIGHT", None),  # the edge
         ("DPAD_DOWN", "focus cell12"), ("DPAD_UP", "key cell12"),  # the view takes it: no move
         ("DPAD_LEFT", "focus cell11"), ("DPAD_UP", "focus cell01"),
         ("TAB", "focus cell02"), ("TAB shift", "focus cell01"), ("DPAD_CENTER", "click cell01")]


def run(device, moves):
    out = ROOT / ("work/focus-check" if engine == "apksim" else "work/art-focus-check")
    out.mkdir(parents=True, exist_ok=True)
    log = out / f"{device}.log"
    with log.open("w") as f:
        app = subprocess.Popen([str(ROOT / "apksim"), "--engine", engine, "--device", device, "--headless", "--control", "auto", str(APK)],
                               stdout=f, stderr=subprocess.STDOUT)
    port = None
    try:
        end = time.time() + 90
        while time.time() < end and app.poll() is None and "first-frame" not in log.read_text(errors="replace"):
            time.sleep(0.2)
        port = re.search(r"control\D+(?:127\.0\.0\.1:)?(\d{4,5})\b", log.read_text(errors="replace"))
        if not port:
            print(f"FAIL {device}: did not start\n" + log.read_text(errors="replace")[-1500:])
            return 1

        def drive(*commands):
            subprocess.run([sys.executable, str(ROOT / "scripts/drive.py"), port[1], *commands], check=True, stdout=subprocess.DEVNULL)

        failed = 0
        drive("logcat on")
        for key, want in moves:
            before = len(log.read_text(errors="replace"))
            drive("key " + key, "wait 300")
            got = re.findall(r"focusfixture: ((?:focus|click|key) cell\d\d)", log.read_text(errors="replace")[before:])
            ok = got == ([want] if want else [])
            failed += not ok
            print(("ok   " if ok else "FAIL ") + f"{device}: {key}: {want or 'nothing'}" + ("" if ok else f", got {got}"))
        return failed
    finally:
        if port:
            subprocess.run([sys.executable, str(ROOT / "scripts/drive.py"), port[1], "quit"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            app.wait(10)
        except subprocess.TimeoutExpired:
            app.terminate()


failures = run("tv", MOVES) + run("phone", [("DPAD_RIGHT", "focus cell00")] + MOVES)
print(f"focus-check: {failures} failed" if failures else "focus-check: ok")
sys.exit(1 if failures else 0)
