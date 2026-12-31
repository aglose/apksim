#!/usr/bin/env python3
"""Three isolated apps and the Mac shell's surface client, entirely headless. Needs a built checkout and Android SDK."""
import os
from pathlib import Path
import platform
import re
import runpy
import select
import subprocess
import sys
from tempfile import TemporaryDirectory, TemporaryFile

from shared_jvm import cross_apks

ROOT = Path(__file__).resolve().parents[1]
helpers = runpy.run_path(str(ROOT / "scripts/headless-os-check.py"))
ctl, wait_for, stats = (helpers[k] for k in ("ctl", "wait_for", "stats"))


def arguments():
    for prefix in (["--engine", "art", "os"], ["os", "--engine", "art"], ["os", "--engine", "apksim"]):
        run = subprocess.run([ROOT / "apksim", *prefix, "--headless", "--help"], capture_output=True, timeout=10)
        assert run.returncode == 0 and b"apksim os --headless" in run.stdout, run
    for bad in (["--engine", "droidsim"], ["--engine", "unknown"], ["--engine", "art", "--shared-jvm", "."],
                ["--engine", "art", "--engine", "apksim"]):
        run = subprocess.run([ROOT / "apksim", "os", "--headless", *bad], capture_output=True, timeout=10)
        assert run.returncode == 2 and run.stderr.startswith(b"apksim os:"), run


def check(apks, surface, art):
    args = [ROOT / "apksim", "os", "--headless", *(["--engine", "art"] if art else []), *apks]
    with TemporaryFile() as log, subprocess.Popen(args, stdout=subprocess.PIPE, bufsize=0, stderr=log,
                                                  env=dict(os.environ, APKSIM_NO_PIN="1")) as proc:
        pids = set()

        def event(pattern):
            assert select.select([proc.stdout], [], [], 20)[0], pattern
            line = proc.stdout.readline().decode().strip()
            match = re.fullmatch(r"\[os\] " + pattern, line)
            assert match, (line, pattern)
            return match

        def child(role):
            port = int(event(role + r" control port (\d+)")[1])
            assert ("engine=art" in ctl(port, "stats")) == art
            pid = stats(port)["pid"]
            assert pid not in pids
            pids.add(pid)
            return port

        def tap(port, label):
            ctl(port, "settle")
            ctl(port, "tap-text " + label)

        try:
            app = child("app")
            wait_for(app, "alpha ready")
            if surface:
                subprocess.run([surface, str(app), "--still"], check=True, timeout=15)
            assert not select.select([proc.stdout], [], [], .1)[0]
            tap(app, "alpha ExpNext")
            peer = child("peer")
            wait_for(peer, "$Worker", cmd="activity")
            wait_for(peer, "worker=beta", "ask=alpha-exp-1")
            wait_for(app, "hidden=home", cmd="sysbars")
            tap(peer, "beta Chain")
            third = child("peer2")
            wait_for(third, "$Worker", cmd="activity")
            wait_for(third, "worker=gamma", "ask=chain-beta")
            if surface:
                subprocess.run([surface, str(third), "--still"], check=True, timeout=15)
            tap(third, "gamma Return")
            wait_for(peer, "beta child=from-gamma:chain-beta", "req=61")
            tap(peer, "beta Return")
            wait_for(app, "alpha got from-beta:alpha-exp-1+from-gamma:chain-beta", "tag=snap-beta b0=1 req=51", "n=1")
            wait_for(app, "hidden=none", cmd="sysbars")
            tap(app, "alpha ImpNext")
            wait_for(peer, "$Worker", cmd="activity")
            wait_for(peer, "ask=alpha-imp-2")
            ctl(peer, "quit")
            event(r"peer exited -?\d+")
            wait_for(app, "alpha got cancel", "req=52", "n=2")
            tap(app, "alpha Ping")
            wait_for(app, "beta=true gamma=false")
            again = child("peer")
            assert ctl(again, "activity") == "none"
            assert stats(again)["frames"] == 0
            ctl(again, "system activate")
            wait_for(again, "beta ready ping=alpha")
            ctl(app, "quit")
            status = proc.wait(timeout=15)
            assert status == 0
            print(("art" if art else "default") + ": nested results, peer exit, cold broadcast and activation passed")
        except Exception:
            log.seek(max(0, log.tell() - 3000))
            print(log.read().decode(errors="replace"), file=sys.stderr)
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=15)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        sys.exit(__doc__)
    arguments()
    with TemporaryDirectory(dir=ROOT / "work", prefix="art os ") as tmp:
        folder = Path(tmp)
        _, apks = cross_apks(folder)
        surface = None
        if platform.system() == "Darwin":
            surface = folder / "surface"
            subprocess.run(["clang", "-O2", "-fobjc-arc", "-framework", "Foundation", "-framework", "IOSurface",
                            "-lbsm", "-o", surface, "scripts/surfacewatch-check.m", "native/surfaceclient.m"],
                           cwd=ROOT, check=True)
        for art in (False, True):
            check(apks, surface, art)
