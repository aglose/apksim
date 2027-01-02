#!/usr/bin/env python3
"""Checks what a push finds and what tapping its notification does (issue 1358), on testapks/push-fixture. The app's
process is FOREGROUND only while the app is in front, which a push library asks before it shows a notification itself;
a tap brings the app back from behind the home or lock screen when it starts an activity, and leaves it behind the home
screen when it starts a broadcast, a service or another app's activity (the lock screen goes for any); a singleTask activity
that runs gets the tap's intent and is not made again; of several activities, the next is in the task of the one before; a notification posted without POST_NOTIFICATIONS is dropped.

    scripts/push-check.py [--engine apksim|art] [LAUNCHER]     three launches and one on ART, or those of one engine;
                                                               exits 1 if any check fails"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
# Beside the working directory where only the scripts are mounted (ci-smoke.sh), else in the checkout.
APK = next(p for p in (Path("push-fixture.apk"), ROOT / "testapks/push-fixture/push-fixture.apk") if p.exists())
GRANT = "permission grant android.permission.POST_NOTIFICATIONS"
LONGEST = 20  # seconds that a busy machine has for a step
LAUNCH = 150  # and for all of a launch: the app ends then, and what is left fails
QUIET = 0.7  # seconds without anything else once all of it is there
# What to do ("posted": until the last push has its notification), what the app logs meanwhile, and the screen in front of it afterwards.
RUNNING = [
    ("in front, not allowed", ["push kind=activity"], ["push activity importance 100"], "none"),
    ("in front", [GRANT, "push kind=activity"], ["push activity importance 100"], "none"),
    ("behind home", ["notifications clear", "home", "push kind=activity"], ["push activity importance 400"], "home"),
    ("tap: activity", ["posted", "notifications open last"], ["opened tap importance 100"], "none"),
    ("tap: broadcast", ["home", "push kind=broadcast", "posted", "notifications open last"],
     ["push broadcast importance 400", "tap broadcast"], "home"),
    ("tap: service", ["push kind=service", "posted", "notifications open last"],
     ["push service importance 400", "tap service"], "home"),
    ("tap: another app's activity", ["push kind=elsewhere", "posted", "notifications open last"], ["push elsewhere importance 400"], "home"),
    ("button: activity", ["push kind=service", "posted", "notifications action 1 1"],
     ["push service importance 400", "opened button importance 100"], "none"),
    ("tap: the running main activity", ["home", "push kind=main", "posted", "notifications open last"], ["push main importance 400", "main again main"], "none"),
    ("behind the lock screen", ["notifications clear", "lock", "push kind=activity"], ["push activity importance 325"], "lock"),
    ("tap there", ["posted", "notifications open last"], ["opened tap importance 100"], "none"),
    ("tap there: broadcast", ["lock", "push kind=broadcast", "posted", "notifications open last"],
     ["push broadcast importance 325", "tap broadcast"], "none"),
    # The second activity is in the first one's task, so finishAffinity() in it leaves the main one: it would log "main ended".
    ("tap: two activities", ["home", "push kind=stack", "posted", "notifications open last"],
     ["push stack importance 400", "opened stack importance 100"], "none"),
]
# The icon of a singleTask activity ends the one over it, which the main one started for a result: it sends none of what it has set.
ICON = [
    ("one started for a result", [GRANT, "push kind=ask", "posted", "notifications open 1"],
     ["push ask importance 100", "main again ask", "opened asked importance 100"], "none"),
    ("the app's icon", ["home", "launcher open 1"], ["main hears 0", "main again null"], "none"),
]
OPEN = ("the app opens from there, where ART starts with --launcher", ["launcher open 1"], ["main importance 100"], "none")
NO_ACTIVITY = [
    ("no activity yet", [GRANT, "push kind=activity"], ["push activity importance 400"], "none"),
    ("tap then", ["posted", "notifications open last"], ["opened tap importance 100"], "none"),
]


def run(name, options, steps, first):
    out = ROOT / "work/push-check"
    out.mkdir(parents=True, exist_ok=True)
    log = out / f"{name}.log"
    with log.open("w") as f:
        app = subprocess.Popen([args.launcher, "--headless", "--control", "auto", "--data-slots", "push" + name.replace("-", ""), "--fresh",
                                "--timeout", str(LAUNCH),
                                *options, str(APK)], stdout=f, stderr=subprocess.STDOUT)
    port, results = None, []

    def text():
        return log.read_text(errors="replace")

    def drive(*commands):
        if app.poll() is not None:  # else each call looks for its port for 20 s
            return ""
        try:
            return subprocess.run([sys.executable, str(Path(__file__).with_name("drive.py")), port[1], *commands],
                                  capture_output=True, text=True, timeout=20).stdout
        except subprocess.TimeoutExpired:
            return ""

    def until(done):
        end = time.time() + LONGEST
        while not done() and time.time() < end and app.poll() is None:
            time.sleep(0.1)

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
        kind = None
        for what, commands, logged, screen in steps:
            if app.poll() is not None:
                check(what, False, f"no app any more (exit {app.poll()}): {text()[-1500:]}")
                break
            before = len(text())
            for command in commands:
                if command == "posted":
                    until(lambda: kind in drive("notifications"))
                    continue
                if command.startswith("push "):
                    kind = command.split("=")[1]
                drive(command)

            def seen():
                hidden = re.findall(r"hidden=(\w+)", drive("sysbars")) or ["?"]
                return re.findall(r"pushfixture: (.+)", text()[before:]), hidden[-1]

            until(lambda: seen() == (logged, screen))
            time.sleep(QUIET)
            got, hidden = seen()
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


LAUNCHES = {
    "apksim": [("running", [], RUNNING, "first-frame"), ("no-activity", ["--no-activity"], NO_ACTIVITY, "control"),
               ("icon", ["--launcher"], ICON, "first-frame")],
    "art": [("icon-art", ["--launcher", "--engine", "art"], [OPEN, *ICON], "first-frame")],
}
parser = argparse.ArgumentParser()
parser.add_argument("--engine", choices=LAUNCHES)
parser.add_argument("launcher", nargs="?", default=str(ROOT / "apksim"))
args = parser.parse_args()
with ThreadPoolExecutor() as pool:
    runs = [pool.submit(run, *launch) for engine in ([args.engine] if args.engine else LAUNCHES) for launch in LAUNCHES[engine]]
    lines = [line for r in runs for line in r.result()]
print("\n".join(line for line, _ in lines))
failures = sum(not ok for _, ok in lines)
print(f"push-check: {failures} failed" if failures else "push-check: ok")
sys.exit(1 if failures else 0)
