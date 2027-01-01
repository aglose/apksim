#!/usr/bin/env python3
"""Checks NativeActivity on a fixture without DEX (testapks/nativeactivity-fixture, issue 1144).

- lifecycle: the fixture's library loads through the existing ELF loader and ANativeActivity_onCreate runs with the
  activity, environment and assets. On the first resume it calls onLowMemory() and onConfigurationChanged(), recreates
  once from its content-rect callback and finishes on the second resume, so the callbacks but the window's, and the
  saved state, arrive in order.
- window-lifecycle: the .Lifecycle component gets the window's callbacks too, on the main thread and in the order AOSP's
  code gives them on a device (not compared with one), over a recreate and a finish. The ANativeActivity_* functions act
  later, on the main looper, called from a thread the JVM never saw too.
- window: the .Window component's thread draws into the ANativeWindow and the pixels are on the screen: at first, after
  Home and back (another window), and turned to landscape (the same one). A pending post, a new lock and a round trip
  through a Java Surface cannot draw after Home. The soft keyboard follows ANativeActivity_showSoftInput and hideSoftInput.
- egl and java-egl: a current EGL surface can swap before the activity finishes, then fails once its window is gone,
  through the NDK, EGL14 and EGL10. A split read binding survives a swap even after destruction.
- load-error: a skipped library reports getDlError's message instead of "null".

No input queue, AConfiguration_* or Vulkan is involved.

    scripts/nativeactivity-check.py                                                      the Mac (a built checkout)
    APKSIM="docker run ... -p 127.0.0.1:PORT:PORT -v DIR:/work IMAGE" PORT=PORT OUTDIR=DIR scripts/nativeactivity-check.py  the Linux image
"""
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import time

from png_pixels import read_png

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/nativeactivity-fixture/nativeactivity-fixture.apk"
OUT = Path(os.environ.get("OUTDIR") or ROOT / "work/nativeactivity-check")
OUT.mkdir(parents=True, exist_ok=True)
PREFIX = "NATIVEACTIVITY "


def said(lines):
    """The fixture's events. The JVM writes a line in pieces, so an event can follow the start of another one's line
    ("[apksim] first-frameNATIVEACTIVITY frames 2")."""
    return [event for line in lines for event in line.split(PREFIX)[1:]]


assert said(["NATIVEACTIVITY start", "[apksim] NATIVEACTIVITY frames 2", "   2597 ms"]) == ["start", "frames 2"]
failures = 0


def check(what, ok, shown=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures += 1
        if shown:
            print("     " + shown.replace("\n", "\n     "))


def command(*args):
    image = os.environ.get("APKSIM")
    if not image:
        return [str(ROOT / "apksim"), "--headless", "--no-autofill", *args, str(APK)]
    shutil.copy(APK, OUT)
    return [*shlex.split(image), "--headless", "--no-autofill", *args, APK.name]


ENV = dict(os.environ, APKSIM_STANDBY="0")


def launch(name, *args):
    try:
        r = subprocess.run(command(*args), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                           errors="replace", timeout=120, env=ENV)
        code, output = r.returncode, r.stdout
    except subprocess.TimeoutExpired as e:
        out = e.stdout or ""
        if isinstance(out, bytes):
            out = out.decode(errors="replace")
        code, output = 124, out + "\n[timed out]\n"
    (OUT / (name + ".log")).write_text(output)
    return code, output.splitlines()


code, lines = launch("lifecycle", "--fresh", "--timeout", "60")
events = said(lines)
names = [event.split()[0] for event in events]
fields = ("sdk=37", "internal=1", "env=1", "clazz=1", "assets=1")  # apksim runs API 37
first = events[0] if events else ""
check("the library loads and ANativeActivity_onCreate runs with the activity and assets",
      code == 0 and first.startswith("create ") and "saved=0" in first and all(k in first for k in fields),
      f"exit {code}\n" + "\n".join(events[:8] or lines[-20:]))
check("the lifecycle run reports the known NativeActivity input gap",
      any("known gap" in line and "NativeActivity" in line and "AInputQueue" in line for line in lines)
      and not any("known gap" in line and "ANativeWindow" in line for line in lines),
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

code, lines = launch("window-lifecycle", "--fresh", "--timeout", "60", "--activity", ".Lifecycle")
events = said(lines)
names = [event.split()[0] for event in events]
up = ["create", "start", "resume", "window-created", "window-resized", "content-rect", "window-redraw", "drawn", "focus"]
check("the window's callbacks arrive in the expected order among the others",
      names == [*up, "asked", "window-resized", "window-attrs", "window-redraw", "drawn",
                "pause", "window-destroyed", "stop", "save", "destroy",
                *up, "pause", "window-destroyed", "stop", "destroy"], "\n".join(events or lines[-20:]))
told = [e for e in events if e.startswith("window-") and not e.startswith("window-attrs")]
check("each window callback comes on the main thread with a window of the display's size",
      len(told) == 10 and all(re.fullmatch(r"window-\w+ w=822 h=1782 fmt=[14]", e) for e in told), "\n".join(told))
check("every frame drawn in onNativeWindowRedrawNeeded is taken", events.count("drawn 0") == 3, "\n".join(events))
# The flags: KEEP_SCREEN_ON (0x80) added, NOT_TOUCHABLE (0x10) added and removed. RGB_565 (4) is NativeActivity's own
# format, RGBA_8888 (1) what the fixture set.
attrs = re.search(r"window-attrs flags=0x([0-9a-f]+) fmt=(\d+)", "\n".join(events))
check("setWindowFlags and setWindowFormat change the window, and the ANativeWindow's format with it",
      told and attrs and int(attrs[1], 16) & 0x90 == 0x80 and attrs[2] == "1"
      and told[0].endswith("fmt=4") and "window-resized w=822 h=1782 fmt=1" in told, "\n".join(events))
check("ANativeActivity_finish, called on a thread of the app's, ends it",
      code == 0 and "FATAL EXCEPTION" not in "\n".join(lines),
      f"exit {code}\n" + "\n".join(lines[-20:]))

code, lines = launch("java-egl", "--fresh", "--timeout", "60", "--activity", ".JavaEgl")
events = said(lines)
skip_egl = code == 0 and events == ["no EGL display"] and sys.platform == "darwin" and not os.environ.get("APKSIM")
if skip_egl:
    print("skip no EGL display on this Mac")
else:
    check("a native parameter error supersedes a Java driver error before native EGL loads",
          events[:1] == ["Java first error ordered"], "\n".join(events))
    events = events[1:]
    swaps = ["live swap taken", "live EGL10 swap taken", "live Java swap taken", "late swap refused",
             "late Java swap refused", "Java read native error", "native read Java error", "one error"]
    check("EGL14, EGL10 and the NDK report EGL_BAD_SURFACE once per late swap of a Java window",
          code == 0 and events[:len(swaps)] == swaps and events[-2:-1] == ["late EGL10 swap refused"],
          "\n".join(events or lines[-20:]))
    check("only the newest of EGL_BAD_NATIVE_WINDOW and EGL_BAD_SURFACE is reported, in either order",
          events[len(swaps):-2] == ["swap error last", "window error last"], "\n".join(events))
    check("EGL14 refuses a new window on the disconnected Java Surface with EGL_BAD_NATIVE_WINDOW",
          events[-1:] == ["late create refused"], "\n".join(events))


def drive(port, *commands):
    r = subprocess.run([sys.executable, str(ROOT / "scripts/drive.py"), port, *commands], stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, timeout=60)
    return r.stdout


def window(egl=False):
    log = OUT / ("egl.log" if egl else "window.log")
    asked = os.environ.get("PORT", "") if os.environ.get("APKSIM") else "auto"
    bind = ["--control-bind", "0.0.0.0"] if os.environ.get("APKSIM") else []
    with log.open("w") as f:
        app = subprocess.Popen(command("--fresh", "--timeout", "110", "--soft-keyboard", "--control", asked, *bind,
                                       "--activity", ".Egl" if egl else ".Window"), stdout=f, stderr=subprocess.STDOUT, env=ENV)

    def events():
        return said(log.read_text(errors="replace").splitlines())

    def wait(event, count):
        """Whether the fixture has said [event] that many times, within 40 s."""
        end = time.monotonic() + 40
        while time.monotonic() < end and app.poll() is None:
            if sum(e == event for e in events()) >= count:
                return True
            time.sleep(0.1)
        return False

    def came(done):
        """The fixture's events once done(events) holds, or after 10 s. It has written what a command makes it say before
        the command answers, but in the image the line then goes through `docker run`, which can be later than the answer."""
        end = time.monotonic() + 10
        while not done(said := events()) and time.monotonic() < end:
            time.sleep(0.05)
        return said

    def has(event):
        return event in came(lambda said: event in said)

    def shows(name, width, height, solid=None):
        """A solid EGL frame, or a red top-left quarter on green (blue in landscape), within 10 s."""
        folder = "/work" if os.environ.get("APKSIM") else str(OUT)
        seen = "no screenshot"
        for _ in range(20):
            (OUT / name).unlink(missing_ok=True)
            seen = drive(port, "wait 500", f"shot {folder}/{name}")
            if (OUT / name).exists():
                w, h, pixels = read_png(OUT / name)
                at = [pixels(x, y)[:3] for x, y in ((9, 9), (w // 2 - 9, h // 2 - 9), (w // 2 + 9, h // 2 - 9),
                                                    (w // 2 - 9, h // 2 + 9), (w - 9, h - 9))]
                seen = f"{w}x{h} {at}"
                red, background = (255, 0, 0), (0, 0, 255) if width > height else (0, 255, 0)
                expected = [solid] * 5 if solid else [red, red, background, background, background]
                if (w, h) == (width, height) and at == expected:
                    return True, seen
        return False, seen

    def keyboard(state):
        """Whether `keyboard` says [state] within 10 s."""
        for _ in range(20):
            answer = drive(port, "keyboard", "wait 500").splitlines()
            if answer and state in answer[0]:
                return True, answer[0]
        return False, "\n".join(answer)

    try:
        if egl:
            started = wait("separate read restored", 1)
            live = ["live swap taken", "same current window", "Java bound window", "live EGL10 swap taken",
                    "separate read bound", "live Java swap taken", "separate read restored"]
            check("Java can get and bind the NDK window as the current EGL draw and read surface",
                  started and events() == live, "\n".join(events() or log.read_text().splitlines()[-20:]))
            if not started:
                return
            port = asked if asked != "auto" else re.search(r"control port (\d+)", log.read_text())[1]
            check("a Java swap of the NDK window delivers the drawn pixels despite a separate red read surface",
                  *shows("egl.png", 822, 1782, solid=(0, 255, 0)))
            drive(port, "memory critical")
            pending = ["read destroyed", "live Java swap taken", "destroyed read still current", "read released"]

            def whole(said):
                return len(said) >= len(live) + len(pending)

            check("a Java swap preserves both bindings after another thread destroys the current read pbuffer",
                  came(whole)[len(live):] == pending, "\n".join(events()))
            check("the swap with a destroyed read pbuffer delivers a new blue frame",
                  *shows("egl-pending.png", 822, 1782, solid=(0, 0, 255)))
            drive(port, "memory critical")
            pending.append("Java read released")
            check("the NDK can swap after Java destroys the read pbuffer, which expires at thread release",
                  came(whole)[len(live):] == pending, "\n".join(events()))
            check("the native swap delivers a new yellow frame", *shows("egl-native.png", 822, 1782, solid=(255, 255, 0)))
            drive(port, "home")
            before = len(live) + len(pending)
            late = came(lambda said: len(said) >= before + 5)[before:]
            check("NDK, EGL14 and EGL10 swaps of the current NDK window fail once each after Home",
                  late[:3] == ["late swap refused", "late Java swap refused", "late EGL10 swap refused"], "\n".join(late))
            check("after Home Java refuses a new window on the wrapper and can destroy the NDK window",
                  late[3:] == ["late create refused", "Java destroyed window"], "\n".join(late))
            drive(port, "quit")
            check("the EGL run ends cleanly", app.wait(20) == 0, log.read_text(errors="replace")[-2000:])
            return
        started = wait("frames 2", 1)
        check("a thread of the app draws into the ANativeWindow", started, log.read_text(errors="replace")[-2000:])
        if not started:
            return
        # VideoSurfaces' diagnostic keeps the first texture alive for three seconds after it was attached.
        collect_after = time.monotonic() + 3.2
        port = asked if asked != "auto" else re.search(r"control port (\d+)", log.read_text())[1]
        check("ANativeActivity_showSoftInput raises the soft keyboard", *keyboard("on, showing"))
        check("releasing one Java Surface leaves another on the same live native window",
              has("roundtrip live"), "\n".join(events()))
        drive(port, "home")
        check("a buffer locked before Home cannot be posted after teardown",
              has("pending post refused"), "\n".join(events()))
        check("a frame drawn after onNativeWindowDestroyed, by a thread that kept the window, is refused",
              has("late frame refused") and "late frame taken" not in events(), "\n".join(events()))
        drive(port, "resume")
        check("the activity gets another window when it is back", wait("frames 2", 2), "\n".join(events()))
        check("neither a saved Surface nor a new one from the retained window reaches the replacement",
              has("roundtrip disconnected"), "\n".join(events()))
        check("a retained window cannot draw to the replacement surface",
              has("retained window disconnected"), "\n".join(events()))
        check("ANativeActivity_hideSoftInput takes the soft keyboard down", *keyboard("on, hidden"))
        check("the screen shows what the library drew", *shows("window.png", 822, 1782))
        before = len(events())
        drive(port, "rotate landscape")
        check("the turned screen shows it at the new size", *shows("window-landscape.png", 1782, 822))
        turned = came(lambda said: any(e.startswith("window-redraw") for e in said[before:]))[before:]
        check("the resize and redraw callbacks both see the landscape window",
              [e for e in turned if e.startswith("window-")] ==
              ["window-resized w=1782 h=822 fmt=4", "window-redraw w=1782 h=822 fmt=4"]
              and not any(e.startswith("unexpected") for e in turned), "\n".join(turned))
        order = [e.split()[0] for e in events()[:before] if not e.startswith(("frames", "content-rect", "configuration", "roundtrip", "pending"))]
        up = ["start", "resume", "window-created", "window-resized", "window-redraw", "focus"]
        check("Home destroys the window before onStop, and coming back makes one",
              order == ["create-window", *up, "pause", "window-destroyed", "stop", "late", "focus", *up[:3], "retained", *up[3:]], "\n".join(events()))
        check("no window callback came on another thread", not any("NOT ON" in e for e in events()), "\n".join(events()))
        time.sleep(max(0, collect_after - time.monotonic()))
        drive(port, "home")
        check("the saved wrapper refuses software and hardware canvases after collection",
              all(has(kind + "canvas refused") for kind in ("", "hardware ", "wide ")), "\n".join(events()))
        check("a Java Surface alone cannot revive the old queue after collection",
              has("wrapper disconnected"), "\n".join(events()))
        drive(port, "quit")
        try:
            code = app.wait(20)
        except subprocess.TimeoutExpired:
            code = "none"
        check("the run ends cleanly", code == 0, f"exit {code}\n" + log.read_text(errors="replace")[-2000:])
    finally:
        if app.poll() is None:
            app.terminate()  # the launcher's: it ends the instance it started
            app.wait(20)


if not skip_egl:
    window(egl=True)
window()

code, lines = launch("load-error", "--fresh", "--timeout", "60", "--skip-library", "nativeactivityfixture")
text = "\n".join(lines)
check("a skipped library reports getDlError's message",
      code == 10 and "Unable to load native library" in text and "skipped (--skip-library)" in text
      and ": null" not in text,
      f"exit {code}\n" + "\n".join(lines[-20:]))

sys.exit(1 if failures else 0)
