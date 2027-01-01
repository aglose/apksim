"""stopped.py CONTROL_PORT ADB_PORT APK: after `am force-stop` the app stays stopped while a plugin's command only asks
something, and runs once one opens an activity. For service-plugin-check.sh; needs no adb."""
import socket
import struct
import sys
import time

CONTROL, ADB = int(sys.argv[1]), int(sys.argv[2])
APK = open(sys.argv[3], "rb").read()
APP = "dev.apksim.manifestfixture"


def say(line):
    with socket.create_connection(("127.0.0.1", CONTROL), timeout=30) as s:
        f = s.makefile("rw")
        f.write(line + "\n")
        f.flush()
        return f.readline().strip()


def shell(line, stdin=b""):
    with socket.create_connection(("127.0.0.1", ADB), timeout=60) as s:
        f = s.makefile("rwb")

        def send(tag, a, b, data=b""):
            f.write(struct.pack("<4s5I", tag, a, b, len(data), sum(data) & 0xffffffff, int.from_bytes(tag, "little") ^ 0xffffffff) + data)
            f.flush()
        send(b"CNXN", 0x01000001, 256 << 10, b"host::\0")
        out = b""
        while True:
            head = f.read(24)
            if len(head) < 24:
                break
            tag, a, _, size, _, _ = struct.unpack("<4s5I", head)
            data = f.read(size)
            if tag == b"CNXN":
                send(b"OPEN", 1, 0, b"exec:" + line.encode() + b"\0")
            elif tag == b"OKAY" and stdin:
                send(b"WRTE", 1, a, stdin[:64 << 10])
                stdin = stdin[64 << 10:]
            elif tag == b"WRTE":
                out += data
                send(b"OKAY", 1, a)
            elif tag == b"CLSE":
                break
        return out.decode().strip()


def until(what, ask, wanted):
    deadline = time.time() + 60
    got = None
    while time.time() < deadline:
        try:
            got = ask()
        except OSError as e:  # the stopped app's process makes way for the next one
            got = e
        if not isinstance(got, OSError) and wanted(got):
            return
        time.sleep(0.1)
    sys.exit(f"stopped.py: {what}: {got!r}")


until("no first activity", lambda: say("stack"), lambda r: "Activity" in r)
shell("am force-stop " + APP)
until("not stopped", lambda: say("stack"), lambda r: r == "none")
until("a stopped app has a process", lambda: shell("pidof " + APP), lambda r: r == "")
until("the plugin does not answer", lambda: say("plugin commands calls"), lambda r: r.startswith("calls"))
if shell("pidof " + APP):
    sys.exit("stopped.py: a plugin's command that only asks something started the stopped app")
print(say(f"plugin commands open {APP}.OtherActivity"))
until("the plugin's command opened nothing", lambda: say("stack"), lambda r: "OtherActivity" in r)
# Installing the build that runs changes nothing. Were the app still taken for stopped, it would start over without an activity.
print(shell(f"cmd package install -r -S {len(APK)}", APK))
if "OtherActivity" not in say("stack"):
    sys.exit("stopped.py: an install took the app that a plugin's command opened for a stopped one")
say("quit")
