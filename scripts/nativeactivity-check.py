#!/usr/bin/env python3
"""Checks NativeActivity's framework path on a minimal non-graphics fixture (testapks/nativeactivity-fixture, issue 1144).

The fixture's library loads through the existing ELF loader and ANativeActivity_onCreate runs with the activity,
environment and assets. On the first resume it calls onLowMemory() and onConfigurationChanged(), recreates once from
its content-rect callback and finishes on the second resume, so start/resume/pause/stop/destroy, focus, content-rect,
configuration, low-memory and saved state arrive in order. A skipped library reports getDlError's message instead of
"null". No ANativeWindow, input queue, EGL/GLES or Vulkan is involved or claimed.

    scripts/nativeactivity-check.py                                                      the Mac (a built checkout)
    APKSIM="docker run ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/nativeactivity-check.py  the Linux image
"""
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/nativeactivity-fixture/nativeactivity-fixture.apk"
OUT = Path(os.environ.get("OUTDIR") or ROOT / "work/nativeactivity-check")
OUT.mkdir(parents=True, exist_ok=True)
PREFIX = "NATIVEACTIVITY "
failures = 0


def check(what, ok, shown=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures += 1
        if shown:
            print("     " + shown.replace("\n", "\n     "))


def launch(name, *args):
    image = os.environ.get("APKSIM")
    if image:
        shutil.copy(APK, OUT)
        apk = APK.name
        cmd = [*shlex.split(image), "--headless", *args, apk]
    else:
        cmd = [str(ROOT / "apksim"), "--headless", *args, str(APK)]
    try:
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                           errors="replace", timeout=120,
                           env=dict(os.environ, APKSIM_STANDBY="0"))
        code, output = r.returncode, r.stdout
    except subprocess.TimeoutExpired as e:
        out = e.stdout or ""
        if isinstance(out, bytes):
            out = out.decode(errors="replace")
        code, output = 124, out + "\n[timed out]\n"
    (OUT / (name + ".log")).write_text(output)
    return code, output.splitlines()


code, lines = launch("lifecycle", "--fresh", "--timeout", "60")
events = [line[len(PREFIX):] for line in lines if line.startswith(PREFIX)]
names = [event.split()[0] for event in events]
fields = ("sdk=37", "internal=1", "env=1", "clazz=1", "assets=1")  # apksim runs API 37
first = events[0] if events else ""
check("the library loads and ANativeActivity_onCreate runs with the activity and assets",
      code == 0 and first.startswith("create ") and "saved=0" in first and all(k in first for k in fields),
      f"exit {code}\n" + "\n".join(events[:8] or lines[-20:]))
check("the lifecycle run reports the known NativeActivity window gap",
      any("known gap" in line and "NativeActivity" in line and "ANativeWindow" in line and "input" in line
          for line in lines),
      "\n".join(lines[-20:]))
check("no NativeActivity framework native is reported as an unshadowed gap",
      "android.app.NativeActivity" not in "\n".join(line for line in lines if "gaps" in line), "\n".join(lines[-20:]))
expected = ["create", "start", "resume", "low-memory", "configuration", "content-rect", "focus",
            "pause", "stop", "save", "destroy", "create", "start", "resume", "pause", "stop", "destroy"]
check("the lifecycle callbacks arrive in the expected order", names == expected,
      "\n".join(events))
rect = next((event for event in events if event.startswith("content-rect ")), "")
coords = rect.split()[1:]
rect_ok = (len(coords) == 4 and all(c.isdigit() for c in coords)
           and int(coords[2]) > int(coords[0]) and int(coords[3]) > int(coords[1]))
check("content-rect carries a non-empty rectangle and focus reports focus",
      rect_ok and "focus 1" in events, "\n".join(events))
second = events[11] if len(events) > 11 else ""
check("the saved state comes back to the recreated activity",
      second.startswith("create ") and "saved=3" in second and all(k in second for k in fields),
      "\n".join(events[11:] or events))
check("the app ended cleanly by finishing its only activity",
      code == 0 and "FATAL EXCEPTION" not in "\n".join(lines),
      f"exit {code}\n" + "\n".join(lines[-20:]))

code, lines = launch("load-error", "--fresh", "--timeout", "60", "--skip-library", "nativeactivityfixture")
text = "\n".join(lines)
check("a skipped library reports getDlError's message",
      code == 10 and "Unable to load native library" in text and "skipped (--skip-library)" in text
      and ": null" not in text,
      f"exit {code}\n" + "\n".join(lines[-20:]))

sys.exit(1 if failures else 0)
