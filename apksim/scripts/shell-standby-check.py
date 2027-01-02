#!/usr/bin/env python3
"""Check the Mac shell's standby demand in a private pool. Run with three launchable test APKs."""
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
LAUNCHER = ROOT / "apksim"


def ctl(port, command):
    with socket.create_connection(("127.0.0.1", port), timeout=5) as sock:
        sock.sendall((command + "\n").encode())
        with sock.makefile() as stream:
            reply = stream.readline().strip()
    if not reply or reply.startswith("error:"):
        raise RuntimeError(f"{command}: {reply!r}")
    return reply


def wait_for(what, check):
    end = time.monotonic() + 25
    while time.monotonic() < end:
        if result := check():
            return result
        time.sleep(.05)
    raise RuntimeError(f"timeout waiting for {what}")


def check_pressure():
    if subprocess.check_output(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]).strip() != b"1":
        raise RuntimeError("need normal memory pressure for standby checks")


def exercise(port, slots):
    def ready(count=None):
        pids = set()
        for path in slots:
            try:
                if path.is_socket():
                    pids.add(int(Path(str(path) + ".pid").read_text()))
            except (FileNotFoundError, ValueError):
                pass  # a handoff just removed the claim, or a new claim is being written
        return pids if count is None or len(pids) == count else None

    def stable(expected):
        # Include both the shell's delayed refill and the old per-instance refill. Check
        # claims as well as sockets, so a JVM still booting would fail the check too.
        time.sleep(2.5)
        check_pressure()
        claims = sum(Path(str(path) + ".pid").exists() for path in slots)
        actual = ready()
        if actual != expected or claims != len(expected):
            raise RuntimeError(f"expected {expected}, got {actual} with {claims} claims")

    def app(index):
        return ctl(port, "state").split("apps=")[1].split()[0].split(",")[index].split(":")

    def launch(index, available):
        check_pressure()
        ctl(port, f"open {index}")
        wait_for("first frame", lambda: int(ctl(port, f"shown {index}")) > 0)
        pid = int(re.search(r"pid=(\d+)", ctl(int(app(index)[2]), "stats"))[1])
        if pid not in available:
            raise RuntimeError(f"app {index} started cold, expected one of {available}, got {pid}")
        return pid

    initial = wait_for("initial pair", lambda: ready(2))
    stable(initial)
    first = launch(0, initial)
    pair = wait_for("refill for two remaining apps", lambda: ready(2))
    if not (initial - {first}).issubset(pair):
        raise RuntimeError("lost the second ready standby")
    second = launch(1, pair)
    # Slot zero was taken, so slot one must satisfy a request for just one.
    stable(pair - {second})
    launch(2, pair - {second})
    stable(set())
    ctl(port, "close 1")
    wait_for("app exit", lambda: app(1)[1] == "stopped")
    spare = wait_for("one replacement", lambda: ready(1))
    stable(spare)
    launch(1, spare)
    stable(set())
    print("shell-standby-check: warm launches, waiting JVMs 2, 2, 1, 0, 1, 0")


def main():
    if len(sys.argv) != 4 or sys.platform != "darwin":
        sys.exit(__doc__)
    check_pressure()
    with tempfile.TemporaryDirectory(dir=ROOT / "work") as home:
        env = dict(os.environ, APKSIM_HOME=home, APKSIM_STANDBY="1", APKSIM_NO_PIN="1",
                   APKSIM_NO_TRAIN="1", APKSIM_APK_AOT_AUTO="0", APKSIM_NO_DEFAULTS="1")
        for key in ("APKSIM_STANDBYS", "APKSIM_STANDBY_REFILL"):
            env.pop(key, None)
        for name in ("app.aot", "app.aot.root", "app.aot.release"):
            src = ROOT / "work" / name
            if src.exists():
                subprocess.run(["/bin/cp", "-cp", src, home], check=True)
        paths = subprocess.check_output([ROOT / "work/runtime/apksim-client", "sock", f"{ROOT}:{home}", "", "8"],
                                        env=env, text=True)
        log = Path(home) / "shell.log"
        cmd = [LAUNCHER, "os", "--control", "auto", "--window", "background", "--weather", "off", *sys.argv[1:]]
        try:
            with log.open("w") as out, subprocess.Popen(cmd, env=env, stdout=out, stderr=subprocess.STDOUT) as shell:
                try:
                    m = wait_for("shell", lambda: re.search(r"shell control port (\d+)", log.read_text()))
                    exercise(int(m[1]), list(map(Path, paths.splitlines())))
                finally:
                    if shell.poll() is None:
                        shell.terminate()
                        shell.wait(timeout=15)
        finally:
            subprocess.run([LAUNCHER, "--stop-standbys"], env=env, check=True)


if __name__ == "__main__":
    main()
