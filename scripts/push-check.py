#!/usr/bin/env python3
"""Checks what a push finds and what tapping its notification does (issue 1358), on testapks/push-fixture. The app's
process is FOREGROUND only while the app is in front, which a push library asks before it shows a notification itself;
a tap brings the app back from behind the home or lock screen when it starts an activity, and leaves it behind the home
screen when it starts a broadcast, a service or another app's activity (the lock screen goes for any); a singleTask activity
that runs gets the tap's intent and is not made again; of several activities, the next is in the task of the one before; a notification posted without POST_NOTIFICATIONS is dropped.

    scripts/push-check.py        on this checkout, four launches, one of them on ART; exits 1 if any check fails"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "testapks/push-fixture/push-fixture.apk"
GRANT = "permission grant android.permission.POST_NOTIFICATIONS"
# What to do, what the app logs meanwhile, and the screen in front of it afterwards.
RUNNING = [
    ("in front, not allowed", ["push kind=activity"], ["push activity importance 100"], "none"),
    ("in front", [GRANT, "push kind=activity"], ["push activity importance 100"], "none"),
    ("behind home", ["notifications clear", "home", "push kind=activity"], ["push activity importance 400"], "home"),
    ("tap: activity", ["notifications open last"], ["opened tap importance 100"], "none"),
    ("tap: broadcast", ["home", "push kind=broadcast", "wait 500", "notifications open last"],
     ["push broadcast importance 400", "tap broadcast"], "home"),
    ("tap: service", ["push kind=service", "wait 500", "notifications open last"],
     ["push service importance 400", "tap service"], "home"),
    ("tap: another app's activity", ["push kind=elsewhere", "wait 500", "notifications open last"], ["push elsewhere importance 400"], "home"),
    ("button: activity", ["push kind=service", "wait 500", "notifications action 1 1"],
     ["push service importance 400", "opened button importance 100"], "none"),
    ("tap: the running main activity", ["home", "push kind=main", "wait 500", "notifications open last"], ["push main importance 400", "main again main"], "none"),
    ("behind the lock screen", ["notifications clear", "lock", "push kind=activity"], ["push activity importance 325"], "lock"),
    ("tap there", ["notifications open last"], ["opened tap importance 100"], "none"),
    ("tap there: broadcast", ["lock", "push kind=broadcast", "wait 500", "notifications open last"],
     ["push broadcast importance 325", "tap broadcast"], "none"),
    # The second activity is in the first one's task, so finishAffinity() in it leaves the main one: it would log "main ended".
    ("tap: two activities", ["home", "push kind=stack", "wait 500", "notifications open last"],
     ["push stack importance 400", "opened stack importance 100"], "none"),
]
# The icon of a singleTask activity ends the one over it, which the main one started for a result: it sends none of what it has set.
ICON = [
    ("one started for a result", [GRANT, "push kind=ask", "wait 500", "notifications open 1"],
     ["push ask importance 100", "main again ask", "opened asked importance 100"], "none"),
    ("the app's icon", ["home", "launcher open 1"], ["main hears 0", "main again null"], "none"),
]
OPEN = ("the app opens from there, where ART starts with --launcher", ["launcher open 1"], ["main importance 100"], "none")
NO_ACTIVITY = [
    ("no activity yet", [GRANT, "push kind=activity"], ["push activity importance 400"], "none"),
    ("tap then", ["notifications open last"], ["opened tap importance 100"], "none"),
]


def run(name, options, steps, first):
    out = ROOT / "work/push-check"
    out.mkdir(parents=True, exist_ok=True)
    log = out / f"{name}.log"
    with log.open("w") as f:
        app = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--control", "auto", "--data-slots", "push" + name.replace("-", ""), "--fresh",
                                *options, str(APK)], stdout=f, stderr=subprocess.STDOUT)
    port, results = None, []

    def text():
        return log.read_text(errors="replace")

    def drive(*commands):
        try:
            return subprocess.run([sys.executable, str(ROOT / "scripts/drive.py"), port[1], *commands],
                                  capture_output=True, text=True, timeout=20).stdout
        except subprocess.TimeoutExpired:
            return ""

    def check(what, ok, got):
        results.append((("ok   " if ok else "FAIL ") + f"{name}: {what}" + ("" if ok else f", got {got}"), ok))

    try:
        end = time.time() + 60
        while time.time() < end and app.poll() is None and not port:
            time.sleep(0.2)
            port = re.search(r"control\D+(?:127\.0\.0\.1:)?(\d{4,5})\b", text()) if first in text() else None
        if not port:
            check("starts", False, text()[-1500:])
            return results
        drive("logcat on", "wait 500")
        for what, commands, logged, screen in steps:
            before = len(text())
            answer = drive(*commands, "wait 700", "sysbars")
            got = re.findall(r"pushfixture: (.+)", text()[before:])
            hidden = (re.findall(r"hidden=(\w+)", answer) or ["?"])[-1]
            check(f"{what}: {', '.join(logged)}; screen in front: {screen}", got == logged and hidden == screen, f"{got}, {hidden}")
            if what.endswith("not allowed"):
                listed = drive("notifications").strip()
                check("a notification without the permission is dropped", listed.endswith("none"), listed)
        return results
    finally:
        if port:
            drive("quit")
        try:
            app.wait(10)
        except subprocess.TimeoutExpired:
            app.terminate()


with ThreadPoolExecutor() as pool:
    runs = [pool.submit(run, "running", [], RUNNING, "first-frame"),
            pool.submit(run, "no-activity", ["--no-activity"], NO_ACTIVITY, "control"),
            pool.submit(run, "icon", ["--launcher"], ICON, "first-frame"),
            pool.submit(run, "icon-art", ["--launcher", "--engine", "art"], [OPEN, *ICON], "first-frame")]
    lines = [line for r in runs for line in r.result()]
print("\n".join(line for line, _ in lines))
failures = sum(not ok for _, ok in lines)
print(f"push-check: {failures} failed" if failures else "push-check: ok")
sys.exit(1 if failures else 0)
