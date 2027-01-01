#!/usr/bin/env python3
"""A serial Bluetooth device played by a program: `bluetooth connect` and `rfcommwatch` (docs/bluetooth.md).

Usage: bluetooth-check.py PORT
Drives a running instance of the test app over its --control port, on apksim://bluetooth?serial=ADDR, which opens a
serial-port socket, writes "hello" and shows what comes back. Before the device is connected the socket must be refused;
once it is, `rfcommwatch` must tell the open and the write, `bluetooth rfcomm send` must reach the screen, and
`bluetooth disconnect` must end the socket on both sides. Exit 0 when it passes, 1 otherwise.
"""
import re
import socket
import sys
import time

ADDR = "00:11:22:33:44:55"
SERIAL = "00001101-0000-1000-8000-00805f9b34fb"


class Line:
    """A control connection."""

    def __init__(self, port):
        self.sock = socket.create_connection(("127.0.0.1", port), 10)
        self.file = self.sock.makefile("rw", encoding="utf-8", newline="\n")

    def read(self, timeout=15.0):
        self.sock.settimeout(timeout)
        line = self.file.readline()
        if not line:
            raise RuntimeError("the connection closed")
        return line.rstrip("\n")

    def ask(self, command):
        self.file.write(command + "\n")
        self.file.flush()
        return self.read()


def expect(what, got, want):
    print(f"{what}: {got}")
    assert got == want, f"{what}: got {got!r}, wanted {want!r}"


def shows(control, want, timeout=15.0):
    deadline = time.time() + timeout
    seen = None
    while time.time() < deadline:
        found = re.search(r'text="serial: ([^"]*)"', control.ask("nodes all"))
        seen = found and found.group(1)
        if seen == want:
            print(f"screen: {seen}")
            return
        time.sleep(0.2)
    raise AssertionError(f"timed out waiting for {want!r}; the screen shows {seen!r}")


def main():
    port = int(sys.argv[1])
    control, watch = Line(port), Line(port)
    control.ask("permission grant android.permission.BLUETOOTH_CONNECT")
    expect("rfcommwatch", watch.ask("rfcommwatch"), "ok rfcommwatch")
    control.ask(f"bluetooth forget {ADDR}")  # an earlier run's
    control.ask(f"open apksim://bluetooth?serial={ADDR}")
    shows(control, "refused")
    expect("event", watch.read(), f"rfcomm refused {ADDR} {SERIAL}")
    control.ask("back")

    expect("connect", control.ask(f"bluetooth connect {ADDR} profiles=none uuids=1101 name=Kitchen Scale"), "ok (connected)")
    expect("devices", control.ask("bluetooth devices"), f'1 device; {ADDR} "Kitchen Scale" connected (no profile)')
    control.ask(f"open apksim://bluetooth?serial={ADDR}")
    opened = watch.read()
    number = opened.split()[2]
    expect("event", opened, f"rfcomm open {number} {ADDR} {SERIAL}")
    expect("event", watch.read(), f"rfcomm write {number} {ADDR} {SERIAL} {b'hello'.hex()}")
    expect("send", control.ask(f"bluetooth rfcomm send {ADDR} 616263"), f"ok (socket {number})")
    shows(control, "616263")
    expect("disconnect", control.ask(f"bluetooth disconnect {ADDR}"), "ok (disconnected)")
    expect("event", watch.read(), f"rfcomm close {number} {ADDR} {SERIAL}")
    shows(control, "closed")
    expect("forget", control.ask(f"bluetooth forget {ADDR}"), "ok (forgotten)")
    control.ask("back")
    print("bluetooth-check: PASS")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    try:
        main()
    except (AssertionError, RuntimeError, OSError) as e:
        print(f"bluetooth-check: FAIL: {e}")
        sys.exit(1)
