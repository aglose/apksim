#!/usr/bin/env python3
"""Checks `--adb emulator` (issue 879, docs/adb.md): the instance is listed by the adb server as `emulator-N` with no
`adb connect`, `adb -s emulator-N shell` works, and `adb emu` reaches its console on port N: `ping`, `avd name`,
`geo fix`, `finger touch`,
`avd status`, apksim's `status` (package and top activity), an unknown command (KO), a wrong `auth` token refused on
a raw socket (when ~/.emulator_console_auth_token has one), and `kill`, which must end the instance with
`[apksim] exit 0: adb emu kill` and drop it from `adb devices`. Then a second instance under an isolated $HOME:
with no token file `adb emu ping` still prints its reply (adb's client skips two OKs even when it sends no auth),
an unreadable token file makes the console refuse every command (fails closed), and an empty one opens it again.

  scripts/adb-emu-check.py APK        (Mac, by hand; adb from PATH, or $ADB)

It starts its own headless instance and the adb server if none runs. Exits non-zero with the reason on the first
failure. Ports 5554-5585 are adb's emulator range: a running emulator keeps its pair, the instance takes the next.
"""
import os
import re
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADB = os.environ.get("ADB", "adb")


def fail(why):
    print("FAILED: " + why)
    sys.exit(1)


def adb(*args):
    r = subprocess.run([ADB, *args], capture_output=True, text=True, timeout=60)
    return r.returncode, (r.stdout + r.stderr).replace("\r\n", "\n").strip()


def raw(console, data):
    """What the console at localhost:CONSOLE sends back for DATA, until it closes."""
    with socket.create_connection(("127.0.0.1", console), timeout=5) as s:
        s.sendall(data)
        got = b""
        while True:
            d = s.recv(4096)
            if not d:
                break
            got += d
    return got.decode(errors="replace")


def start(env=None):
    """A headless `--adb emulator` instance, booted: (process, log file, serial, console port)."""
    log = tempfile.NamedTemporaryFile(prefix="adb-emu-check-", suffix=".log", delete=False)
    proc = subprocess.Popen([os.path.join(ROOT, "apksim"), "--headless", "--adb", "emulator", sys.argv[1]],
                            stdout=log, stderr=subprocess.STDOUT, env=env)
    serial = None
    deadline = time.time() + 120
    while time.time() < deadline and serial is None:
        m = re.search(r"\(emulator-(\d+):", open(log.name).read())
        if m:
            serial = "emulator-" + m.group(1)
        elif proc.poll() is not None:
            fail("the instance ended: " + open(log.name).read()[-2000:])
        else:
            time.sleep(0.2)
    if serial is None:
        proc.kill()
        fail("no `adb device on` line")
    while time.time() < deadline:
        if adb("-s", serial, "shell", "getprop", "sys.boot_completed")[1] == "1":
            break
        time.sleep(0.5)
    else:
        proc.kill()
        fail(serial + " never answered `shell getprop sys.boot_completed` with 1; adb devices: " + adb("devices")[1])
    return proc, log, serial, int(serial.split("-")[1])


def kill(proc, log, serial, env=None):
    r = subprocess.run([ADB, "-s", serial, "emu", "kill"], capture_output=True, text=True, timeout=60, env=env)
    if "OK: killing emulator, bye bye" not in r.stdout + r.stderr:
        fail("emu kill: " + r.stdout + r.stderr)
    try:
        status = proc.wait(timeout=30)
    except subprocess.TimeoutExpired:
        fail("still running 30 s after emu kill")
    text = open(log.name).read()
    if status != 0 or "[apksim] exit 0: adb emu kill" not in text:
        fail("emu kill: status %d, log tail %s" % (status, text[-1000:]))
    time.sleep(1)
    if serial in adb("devices")[1]:
        fail(serial + " is still listed after kill")


def isolated_home():
    """No token file, an unreadable one, an empty one: under a $HOME of the check's own (adb's client reads $HOME)."""
    home = tempfile.mkdtemp(prefix="adb-emu-home-")
    env = dict(os.environ, HOME=home)
    proc, log, serial, console = start(env)
    token = os.path.join(home, ".emulator_console_auth_token")
    try:
        r = subprocess.run([ADB, "-s", serial, "emu", "ping"], capture_output=True, text=True, timeout=60, env=env)
        out = (r.stdout + r.stderr).replace("\r\n", "\n").strip()
        if out != "I am alive!\nOK":
            fail("emu ping with no token file: %r" % out)
        print("ok: no token file: emu ping answers")
        with open(token, "w") as f:
            f.write("a-token\n")
        os.chmod(token, 0)
        text = raw(console, b"auth a-token\r\nping\r\nkill\r\nquit\r\n")
        if "KO: cannot read" not in text or "I am alive" in text or "killing" in text or proc.poll() is not None:
            fail("an unreadable token file: %r" % text)
        print("ok: an unreadable token file refuses every command")
        os.chmod(token, 0o600)
        open(token, "w").close()
        kill(proc, log, serial, env)
        print("ok: an empty token file: emu kill")
    finally:
        if proc.poll() is None:
            proc.kill()
        os.unlink(log.name)
        if os.path.exists(token):
            os.chmod(token, 0o600)
            os.unlink(token)
        os.rmdir(home)


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    adb("start-server")
    proc, log, serial, console = start()
    try:
        listed = adb("devices")[1]
        if not re.search(r"^" + serial + r"\s+device$", listed, re.M):
            fail(serial + " is not listed: " + listed)
        print("ok: listed and booted as " + serial)
        for cmd, want in [(["ping"], "I am alive!\nOK"), (["avd", "name"], "apksim_phone\nOK"),
                          (["avd", "status"], "virtual device is running\nOK")]:
            rc, out = adb("-s", serial, "emu", *cmd)
            if rc != 0 or out != want:
                fail("emu %s: %r (status %d), want %r" % (" ".join(cmd), out, rc, want))
            print("ok: emu " + " ".join(cmd))
        rc, out = adb("-s", serial, "emu", "status")
        if "package: dev.apksim.composeapp" not in out or "activity: dev.apksim.composeapp." not in out or not out.endswith("OK"):
            fail("emu status: " + out)
        print("ok: emu status (" + out.replace("\n", "; ") + ")")
        # geo fix is longitude first; finger 1 is the enrolled one, and no prompt is showing for it to answer.
        for cmd, want in [(["geo", "fix", "2.35", "48.85"], "OK"), (["finger", "touch", "1"], "OK"), (["finger", "remove"], "OK")]:
            rc, out = adb("-s", serial, "emu", *cmd)
            if rc != 0 or out != want:
                fail("emu %s: %r (status %d), want %r" % (" ".join(cmd), out, rc, want))
        out = adb("-s", serial, "shell", "apksim", "location")[1]
        if out != "48.850000, 2.350000":
            fail("emu geo fix left the device at " + out)
        for cmd in (["geo", "fix", "999", "99"], ["geo", "fix", "1", "none"], ["geo", "fix", "2,35", "48,85"], ["geo"], ["finger", "touch"]):
            out = adb("-s", serial, "emu", *cmd)[1]
            if not out.startswith("KO: ") or "unknown command" in out:
                fail("emu %s: %r, want a KO with the reason" % (" ".join(cmd), out))
        adb("-s", serial, "shell", "apksim", "biometrics", "enroll")
        adb("-s", serial, "shell", "apksim", "tap", "515", "1690")
        time.sleep(2)
        adb("-s", serial, "shell", "apksim", "tap-text", "Unlock")
        time.sleep(1)
        for finger, showing in (("9999", True), ("1", False)):
            out = adb("-s", serial, "emu", "finger", "touch", finger)[1]
            state = adb("-s", serial, "shell", "apksim", "biometrics")[1]
            if out != "OK" or ("prompt showing" in state) != showing:
                fail("emu finger touch %s: %r, then %r" % (finger, out, state))
        print("ok: emu geo fix, finger touch and remove")
        rc, out = adb("-s", serial, "emu", "sms", "send", "1", "2")
        if not out.startswith("KO: unknown command"):
            fail("emu sms: " + out)
        print("ok: an unknown command is KO")
        token_file = os.path.expanduser("~/.emulator_console_auth_token")
        if os.path.isfile(token_file) and open(token_file).read().strip():
            text = raw(console, b"auth not-the-token\r\nping\r\nquit\r\n")
            if "KO: authentication token does not match" not in text or "I am alive" in text:
                fail("a wrong token: " + text)
            print("ok: a wrong token is refused")
        with socket.create_connection(("127.0.0.1", console), timeout=5) as s:
            s.sendall(b"POST / HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\n\r\nkill\n")
            s.settimeout(5)
            got = b""
            while True:
                d = s.recv(4096)
                if not d:
                    break
                got += d
        time.sleep(0.5)
        if proc.poll() is not None or b"killing" in got:
            fail("an HTTP request with kill in its body ended the instance: " + got.decode(errors="replace"))
        print("ok: an HTTP request is dropped, its body never read")
        kill(proc, log, serial)
        print("ok: emu kill (exit 0: adb emu kill, no longer listed)")
    finally:
        if proc.poll() is None:
            proc.kill()
        os.unlink(log.name)
    isolated_home()
    print("adb emu checks passed")


if __name__ == "__main__":
    main()
