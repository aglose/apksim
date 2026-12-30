#!/usr/bin/env python3
"""Android system properties (SysProps, PropSpec: `--prop NAME=VALUE` and `adb shell setprop`; issue 1627) in the test app.

Usage: prop-check.py APK [--apksim COMMAND] [--ports FIRST]

Headless, on a Mac or in the Linux image, with no adb needed (it speaks to the --adb port itself):
- a cold launch and a warm one, which a standby takes: the Application's static initializer and onCreate read each value from Java, and onCreate from native code,
  whole, with quotes, commas, `=`, a line break and what looks like an option of apksim's in it; `getprop` prints it; the
  last of two options for one name wins, an empty one takes it back; Build.BRAND comes from ro.product.brand; and native
  code reads the DISPLAY that --build gave as ro.build.display.id (issue 1672);
- `setprop` changes one, keeps to Android's limits, and gives a ro. property a value once;
- what Android refuses ends the launch with status 2 and one line that says why;
- the processes of an `apksim maestro` run (-Dapksim.propsFile): the second has what the first was given and what setprop
  made of it since, not what the launch options still say.
Without the feature the first launch ends with status 2: no such option. Exit 0 when everything passes, 1 otherwise.
"""
import argparse
import os
import re
import shlex
import socket
import struct
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NAME = "debug.apksim.launch"
# A shell, the launcher's hand-off, the JVM's command line or a list of options would each stumble over some of it.
TRICKY = "a=b, \"c d\" 'e' $HOME `id` \\ é -Dapksim.headless=false -Dapksim.gles.dir=/x\n--no-sandbox"
failures = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        failures.append(what)


class Instance:
    def __init__(self, args, out, *options, warm=False):
        self.adb = args.ports + 1
        self.log_path = os.path.join(out, "run.log")
        env = dict(os.environ, APKSIM_LOGCAT="1", APKSIM_NO_DEFAULTS="1", APKSIM_STANDBY="1" if warm else "0",
                   APKSIM_STANDBY_REFILL="0")
        with open(self.log_path, "w") as log:
            self.proc = subprocess.Popen(
                [*args.apksim, "--headless", "--data-slots", "propcheck", "--control", str(args.ports), "--adb", str(self.adb),
                 *options, args.apk], stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env, cwd=ROOT)
        self.control = args.ports
        deadline = time.time() + 120
        while "first-frame" not in self.log():
            if self.proc.poll() is not None or time.time() > deadline:
                raise SystemExit(f"FAIL no first frame ({self.proc.poll()}):\n{self.log()[-3000:]}")
            time.sleep(.1)

    def log(self):
        with open(self.log_path, encoding="utf-8", errors="replace") as f:
            return f.read()

    def say(self, line):
        with socket.create_connection(("127.0.0.1", self.control), timeout=30) as s:
            f = s.makefile("rw")
            f.write(line + "\n")
            f.flush()
            return f.readline().strip()

    def shell(self, line):
        """(output, exit status) of a line of `adb shell`."""
        with socket.create_connection(("127.0.0.1", self.adb), timeout=30) as s:
            f = s.makefile("rwb")

            def send(tag, a, b, data=b""):
                f.write(struct.pack("<4s5I", tag, a, b, len(data), sum(data) & 0xffffffff, int.from_bytes(tag, "little") ^ 0xffffffff) + data)
                f.flush()
            send(b"CNXN", 0x01000001, 256 << 10, b"host::features=shell_v2\0")
            got, status = b"", None
            while True:
                tag, a, _, size, _, _ = struct.unpack("<4s5I", f.read(24))
                data = f.read(size)
                if tag == b"CNXN":
                    send(b"OPEN", 1, 0, b"shell,v2,raw:" + line.encode() + b"\0")
                elif tag == b"WRTE":
                    got += data
                    send(b"OKAY", 1, a)
                elif tag == b"CLSE":
                    break
        out = b""
        while got:
            kind, size = struct.unpack("<BI", got[:5])
            if kind == 3:
                status = got[5]
            else:
                out += got[5:5 + size]
            got = got[5 + size:]
        return out.decode(), status

    def quit(self):
        try:
            self.say("quit")
        except OSError:
            pass
        self.proc.wait(30)


def created(app):
    """What Application.onCreate read (ComposeApp.kt): (from Java, from native code, Build.BRAND, whether its class's static
    initializer had read the same)."""
    m = re.search(r"property: java=\[(.*?)\] native=\[(.*?)\] brand=(\S+) init=(\S+)", app.log(), re.S)
    return m and m.groups()


def native_display(app):
    """ro.build.display.id as native code read it in Application.onCreate."""
    m = re.search(r"property: java=.*? display=\[(.*?)\]", app.log(), re.S)
    return m and m[1]


def standby(args):
    """Boots a standby and waits until it takes launches. Its socket's name: apksim-client sock ROOT FLAGS."""
    env = dict(os.environ, APKSIM_STANDBY="1")
    subprocess.run([*args.apksim, "--spawn-standby", ""], env=env, check=True)
    launcher = os.path.realpath(subprocess.run(["which", args.apksim[0]], capture_output=True, text=True).stdout.strip() or args.apksim[0])
    root = os.path.dirname(launcher)
    sock = subprocess.run([os.path.join(root, "work/runtime/apksim-client"), "sock", root, ""], capture_output=True, text=True).stdout.strip()
    deadline = time.time() + 90
    while not os.path.exists(sock) and time.time() < deadline:
        time.sleep(.2)
    return os.path.exists(sock), sock


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("apk", type=os.path.abspath)
    p.add_argument("--apksim", type=shlex.split, default=[os.path.join(ROOT, "apksim")])
    p.add_argument("--ports", type=int, default=7648, help="the control port; the adb port is the next one")
    args = p.parse_args()
    options = ("--prop", f"{NAME}=first", "--prop", f"{NAME}={TRICKY}", "--prop", "ro.product.brand=PropBrand",
               "--prop", "debug.apksim.gone=x", "--prop", "debug.apksim.gone=", "--prop", "log.tag.PropCheck=V",
               "--build", "DISPLAY=Prop Check 1")
    with tempfile.TemporaryDirectory(prefix="prop-check-") as out:
        for how in ("cold", "warm"):
            if how == "warm":
                ready, sock = standby(args)
                check(ready, "a standby is ready" + ("" if ready else f" ({sock}.log)"))
            app = Instance(args, out, *options, warm=how == "warm")
            pid = re.search(r"\bpid[= ](\d+)", app.say("stats"))
            check(pid and (int(pid[1]) == app.proc.pid) == (how == "cold"), f"the launch is {how}: {pid and pid[0]}, launched as {app.proc.pid}")
            check(created(app) == (TRICKY, TRICKY, "PropBrand", "true"), f"{how}: Application.onCreate reads the values in Java and native code, and its class's initializer did: {created(app)}")
            check(native_display(app) == "Prop Check 1", f"{how}: native code reads --build DISPLAY as ro.build.display.id: {native_display(app)}")
            check(app.shell("getprop " + NAME) == (TRICKY + "\n", 0), f"{how}: getprop prints it")
            check(app.shell("getprop debug.apksim.gone unset") == ("unset\n", 0), f"{how}: an empty value takes an earlier option back")
            app.quit()

        file = os.path.join(out, "system-properties")
        run = ("--jvm", "-Dapksim.propsFile=" + file)
        app = Instance(args, out, *options, *run)
        for line, wants in ((f"setprop {NAME} 'set \"live\", a=b'", 0), ("setprop debug.apksim.gone back", 0),
                            ("setprop debug.apksim.long " + "é" * 45 + "x", 0), ("setprop debug.apksim.long " + "é" * 46, 1),
                            ("setprop ro.apksim.long " + "x" * 300, 0), ("setprop ro.apksim.long y", 1), ("setprop ro.product.brand Other", 1),
                            ("setprop ro.product.model Other", 1), ("setprop ro.build.version.sdk 30", 1), ("setprop debug..x 1", 1),
                            ("setprop debug.x. 1", 1), ("setprop 'debug x' 1", 1), ("setprop debug/x 1", 1), ("setprop debug.x two words", 1),
                            ("setprop log.tag.PropCheck ''", 0)):
            said, status = app.shell(line)
            check(status == wants and bool(said) == bool(wants), f"{line[:60]}: {status} {said.strip()[:150]}")
        kept = {"debug.apksim.gone": "back", NAME: "set \"live\", a=b", "debug.apksim.long": "é" * 45 + "x", "ro.apksim.long": "x" * 300,
                "ro.product.brand": "PropBrand", "log.tag.PropCheck": ""}
        check(all(app.shell("getprop " + n) == (v + "\n", 0) for n, v in kept.items()), "getprop has what was set, and nothing of what was refused")
        app.say("debug layout on")
        check(app.shell("getprop debug.layout") == ("true\n", 0), "`debug layout` sets the property that getprop reads")
        app.say("debug layout off")
        for value, then in (("1", "false"), ("true", "false"), ("0", "true"), ("''", "true")):  # as Android reads debug.layout
            app.shell("setprop debug.layout " + value)
            app.say("debug layout toggle")
            check(app.shell("getprop debug.layout") == (then + "\n", 0), f"`debug layout toggle` after setprop debug.layout {value}: {then}")
        app.say("debug layout off")
        app.shell("am force-stop dev.apksim.other")  # (nothing: another app's)
        app.quit()
        app = Instance(args, out, *options, *run)
        check(created(app) == ("set \"live\", a=b",) * 2 + ("PropBrand", "true"), f"the next process of a maestro run starts with what setprop set: {created(app)}")
        check(all(app.shell("getprop " + n) == (v + "\n", 0) for n, v in kept.items()), "and has all of it, though its launch options are the first one's")
        app.quit()

        for bad, why in (("debug..x=1", "not a property name"), (".x=1", "not a property name"), ("a b=1", "not a property name"),
                         ("a/b=1", "not a property name"), ("debug.x=" + "x" * 92, "longer than 91 bytes"),
                         ("ro.build.version.sdk=30", "the API level"), ("=1", "NAME=VALUE"), ("debug.x", "NAME=VALUE")):
            r = subprocess.run([*args.apksim, "--headless", "--prop", bad, args.apk], capture_output=True, text=True, timeout=120,
                               env=dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1"), stdin=subprocess.DEVNULL)
            check(r.returncode == 2 and why in r.stderr, f"--prop {bad[:30]} ends the launch: {r.returncode} {r.stderr.strip()[:200]}")
    print("prop check: " + (f"{len(failures)} failed" if failures else "ok"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
