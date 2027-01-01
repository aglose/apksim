#!/usr/bin/env python3
"""agent-device (github.com/callstack/agent-device), a command line for AI agents, drives the test app over adb, unmodified.

Usage: agent-device-check.py APP.apk                       launches ./apksim headless with --adb
       agent-device-check.py --serial localhost:PORT       an instance that is already running the test app
       --agent-device FILE    a copy to use instead of the pinned one, such as a newer release to try

The pinned release comes from npm into work/agent-device, checked against the hash below; it has no dependencies, and its
install scripts do not run. Needs adb and Node 22.12 or newer. Everything agent-device keeps goes into a folder of this run.
"""
import argparse
import glob
import json
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION = "0.22.23"
INTEGRITY = "sha512-KcNwOi4nLAl3TqriWJ1HvNvJzoN8GxxXdbLgtJHaekNpbkgPDGEoMKncvc7YE+9Ui/Q3nQfo4ISxsyaPCfT6bg=="
PKG = "dev.apksim.composeapp"


def node():
    """The folder of a Node that is new enough: the PATH's, or one a GitHub runner has beside it."""
    found = [shutil.which("node"), *sorted(glob.glob(os.environ.get("RUNNER_TOOL_CACHE", "/opt/hostedtoolcache") + "/node/*/*/bin/node"), reverse=True)]
    for path in filter(None, found):
        version = subprocess.run([path, "--version"], capture_output=True, text=True).stdout
        numbers = re.match(r"v(\d+)\.(\d+)", version)
        if numbers and (int(numbers[1]), int(numbers[2])) >= (22, 12):
            return os.path.dirname(path)
    sys.exit("agent-device-check: needs Node 22.12 or newer")


def install(env):
    home = ROOT / "work/agent-device" / VERSION
    tool = home / "node_modules/.bin/agent-device"
    if tool.exists():
        return tool
    home.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=home.parent) as tmp:
        for wait in (5, 20, 0):  # the registry has bad moments
            done = subprocess.run(["npm", "install", "--prefix", tmp, "--ignore-scripts", "--no-audit", "--no-fund", "--omit=peer",
                                   f"agent-device@{VERSION}"], env=env, capture_output=True, text=True, timeout=180)
            if done.returncode == 0:
                break
            if not wait:
                sys.exit(f"agent-device-check: npm install failed: {done.stderr[-800:]}")
            time.sleep(wait)
        packages = json.loads((Path(tmp) / "package-lock.json").read_text())["packages"]
        if packages["node_modules/agent-device"]["integrity"] != INTEGRITY or len(packages) != 2:
            sys.exit(f"agent-device-check: npm gave another agent-device {VERSION} than the pinned one")
        # Whole or not at all: a run that is stopped here leaves no half of it, and one beside this may be first.
        whole = Path(tempfile.mkdtemp(dir=home.parent)) / VERSION
        shutil.copytree(tmp, whole, symlinks=True)
        try:
            whole.rename(home)
        except OSError:
            if not tool.exists():
                raise
        shutil.rmtree(whole.parent, ignore_errors=True)
    return tool


class Check:
    def __init__(self, tool, serial, env, out):
        self.tool, self.serial, self.env, self.out = tool, serial, env, out
        self.failed = 0

    def run(self, *args, timeout=60):
        """One agent-device command on the instance: whether it succeeded, and what it printed."""
        began = time.monotonic()
        done = subprocess.run([self.tool, *args, "--platform", "android", "--serial", self.serial], env=self.env, cwd=self.out,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=timeout)
        self.last = f"{' '.join(args)} ({time.monotonic() - began:.1f} s, status {done.returncode})\n{done.stdout}"
        return done.returncode == 0, done.stdout

    def adb(self, *args):
        return subprocess.run(["adb", "-s", self.serial, "shell", *args], capture_output=True, text=True, timeout=30).stdout.strip()

    def expect(self, what, ok):
        print(("PASS " if ok else "FAIL ") + what, flush=True)
        if not ok:
            self.failed += 1
            print(self.last[:3000], flush=True)

    def all(self):
        ok, text = self.run("open", PKG)
        self.expect("open starts the app and returns its screen", ok and '"Open Item 1"' in text and "Search places" in text)
        ok, text = self.run("snapshot", "-i")
        self.expect("snapshot reads the screen", ok and '"Open Item 1"' in text)
        ok, text = self.run("apps")
        self.expect("apps lists the app", ok and f"({PKG})" in text)
        ok, text = self.run("fill", "editable=true", "Kyoto", "--settle")
        self.expect("fill types into the search field", ok and self.run("wait", "text", "Item 2", "10000")[0]
                    and self.run("is", "absent", 'text="Open Item 1"')[0])
        ok, _ = self.run("press", 'text="Trips"', "--settle")
        self.expect("press changes the screen", ok and self.run("wait", "text", "Italian vacation", "10000")[0])

        shot = self.out / "shot.png"
        ok, _ = self.run("screenshot", str(shot))
        size = struct.unpack(">II", shot.read_bytes()[16:24]) if shot.exists() else None
        portrait = self.adb("wm", "size").split()[-1]
        self.expect("screenshot has the display's pixels", ok and size and "%dx%d" % size == portrait)
        ok, _ = self.run("orientation", "landscape-left")
        turned = self.adb("wm", "size").split()[-1]
        self.expect("orientation turns the display", ok and turned == "x".join(reversed(portrait.split("x"))))
        ok, _ = self.run("orientation", "portrait")
        self.expect("and back", ok and self.adb("wm", "size").split()[-1] == portrait)

        before = self.adb("pidof", PKG)
        ok, text = self.run("open", PKG, "--relaunch", timeout=90)
        self.expect("open --relaunch starts the app afresh", ok and before and "Search places" in text)
        # On Home's long list: the first item has gone once the list has moved.
        movie = self.out / "movie.mp4"
        started, _ = self.run("record", "start", str(movie))
        moved = self.run("scroll", "down", "--settle")[0] and self.run("wait", "absent", 'text="Item 1"', "10000")[0]
        self.expect("scroll moves the list", moved)
        ok, _ = self.run("record", "stop") if started else (False, "")
        data = movie.read_bytes() if movie.exists() else b""
        self.expect("record writes a movie of the screen", ok and data[4:8] == b"ftyp" and b"moov" in data and b"avc1" in data)
        ok, _ = self.run("close")
        self.expect("close ends the session", ok)


def quietly(command, env):
    try:
        subprocess.run(command, env=env, capture_output=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        print(f"agent-device-check: clean-up: {e}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("apk", nargs="?")
    parser.add_argument("--serial")
    parser.add_argument("--agent-device", type=Path)
    args = parser.parse_args()
    if bool(args.apk) == bool(args.serial):
        parser.error("give an APK or --serial")
    with tempfile.TemporaryDirectory(prefix="agent-device-check-") as tmp:
        out = Path(tmp)
        # Nothing of the user's own agent-device, and the PATH's adb: another version's would restart the adb server.
        env = {k: v for k, v in os.environ.items() if not k.startswith("AGENT_DEVICE_") and k not in ("ANDROID_HOME", "ANDROID_SDK_ROOT")}
        env.update(AGENT_DEVICE_STATE_DIR=str(out / "state"), AGENT_DEVICE_NO_UPDATE_NOTIFIER="1", HOME=str(out),
                   ADB_VENDOR_KEYS=str(Path.home() / ".android"), npm_config_cache=str(out / "npm"))
        env["PATH"] = node() + os.pathsep + env["PATH"]
        tool = args.agent_device.resolve() if args.agent_device else install(env)
        sim, serial = None, args.serial
        try:
            if args.apk:
                log = out / "apksim.log"
                with open(log, "w") as to:
                    sim = subprocess.Popen([ROOT / "apksim", "--headless", "--fresh", "--no-network", "--adb", "auto", args.apk], stdout=to,
                                           stderr=subprocess.STDOUT, cwd=ROOT)
                end = time.monotonic() + 90
                while not ((port := re.search(r"adb device on localhost:(\d+)", log.read_text())) and "first-frame" in log.read_text()):
                    if sim.poll() is not None or time.monotonic() > end:
                        sys.exit(f"agent-device-check: no app\n{log.read_text()[-2000:]}")
                    time.sleep(0.2)
                serial = f"localhost:{port[1]}"
            said = subprocess.run(["adb", "connect", serial], capture_output=True, text=True, timeout=30).stdout  # its status is 0 either way
            if "connected to" not in said:
                sys.exit(f"agent-device-check: {said.strip()}")
            check = Check(tool, serial, env, out)
            check.all()
            if check.failed and sim:
                print(log.read_text()[-2000:])
        finally:
            quietly([tool, "daemon", "stop"], env)
            if serial:
                quietly(["adb", "disconnect", serial], env)
            if sim:
                sim.send_signal(signal.SIGTERM)
                try:
                    sim.wait(20)
                except subprocess.TimeoutExpired:
                    sim.kill()
    sys.exit(f"agent-device-check: {check.failed} failed" if check.failed else None)


if __name__ == "__main__":
    main()
