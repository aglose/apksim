#!/usr/bin/env python3
"""A small client for package-linux-check.sh, written against what docs promise only: the launcher's options, the
control channel's one-line answers and the exit status. Shares no code with apksim's scripts.

  client.py [--offline] --out DIR -- LAUNCHER... APK    runs the APK headless: ready, one frame, a clean end
  client.py --compare A.png B.png                       fails unless both hold the same pixels below the status bar"""
import os
import socket
import struct
import subprocess
import sys
import time
import zlib

STATUS_BAR = 60  # rows left out of a comparison: the status bar shows the time


def die(message):
    sys.exit("client: " + message)


def loopback_only():
    """Brings up lo in this network namespace, and fails if any other interface is there."""
    import fcntl
    names = [name for _, name in socket.if_nameindex()]
    if names != ["lo"]:
        die("not offline: interfaces " + ", ".join(names))
    with socket.socket() as s:
        request = struct.pack("16sh", b"lo", 0x1 | 0x40)  # IFF_UP | IFF_RUNNING
        try:
            fcntl.ioctl(s, 0x8914, request)  # SIOCSIFFLAGS
        except PermissionError:
            pass  # an ordinary user, for whom --loopback brought it up


def png(path):
    """(width, height, rows) of an 8-bit RGB or RGBA PNG, its rows as RGB."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        die(path + " is not a PNG")
    at, packed, width = 8, b"", 0
    while at < len(data):
        size, kind = struct.unpack(">I4s", data[at:at + 8])
        body = data[at + 8:at + 8 + size]
        if kind == b"IHDR":
            width, height, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8 or color not in (2, 6) or interlace:
                die(path + ": unexpected PNG format")
            bpp = 3 if color == 2 else 4
        elif kind == b"IDAT":
            packed += body
        at += size + 12
    raw, stride, rows, last = zlib.decompress(packed), width * bpp, [], bytearray(width * bpp)
    for y in range(height):
        kind = raw[y * (stride + 1)]
        row = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for x in range(stride):
            a = row[x - bpp] if x >= bpp else 0
            b, c = last[x], last[x - bpp] if x >= bpp else 0
            if kind == 1: p = a
            elif kind == 2: p = b
            elif kind == 3: p = (a + b) // 2
            elif kind == 4:
                e = a + b - c
                p = min((abs(e - a), 0, a), (abs(e - b), 1, b), (abs(e - c), 2, c))[2]
            else: p = 0
            row[x] = (row[x] + p) & 255
        rows.append(bytes(row) if bpp == 3 else bytes(v for i, v in enumerate(row) if i % 4 != 3))
        last = row
    return width, height, rows


def compare(a, b):
    (wa, ha, ra), (wb, hb, rb) = png(a), png(b)
    if (wa, ha) != (wb, hb):
        die(f"{wa}x{ha} against {wb}x{hb}")
    differ = [y for y in range(STATUS_BAR, ha) if ra[y] != rb[y]]
    if differ:
        die(f"{len(differ)} of {ha} rows differ, from row {differ[0]}")
    if len(set(ra[STATUS_BAR:])) < 10:
        die("a blank frame")
    print(f"client: the same {wa}x{ha} pixels")


class Control:
    def __init__(self, port):
        self.socket = socket.create_connection(("127.0.0.1", port), timeout=60)
        self.lines = self.socket.makefile("rw", encoding="utf-8")

    def ask(self, command):
        self.lines.write(command + "\n")
        self.lines.flush()
        return self.lines.readline().rstrip("\n")


def run(command, out):
    os.makedirs(out, exist_ok=True)
    frame = os.path.join(os.path.abspath(out), "frame.png")
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    launcher, apk = command[:-1], command[-1]
    start = time.monotonic()
    with open(os.path.join(out, "app.log"), "wb") as log:
        app = subprocess.Popen(launcher + ["--headless", "--control", str(port), apk],
                               stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    try:
        control = None
        while control is None or control.ask("ping") != "pong":
            if app.poll() is not None:
                die(f"the launcher ended with {app.returncode} before it was ready")
            if time.monotonic() - start > 120:
                die("not ready after 120 s")
            try:
                control = control or Control(port)
            except OSError:
                time.sleep(0.02)
        ready = time.monotonic() - start
        settled = control.ask("settle")
        answer = control.ask("shot " + frame)
        if not answer.startswith("ok") or not os.path.getsize(frame):
            die("shot: " + answer)
        control.ask("quit")
        status = app.wait(timeout=30)
        if status != 0:
            die(f"quit ended with status {status}")
    except BaseException:
        app.kill()
        with open(os.path.join(out, "app.log"), errors="replace") as log:
            sys.stderr.write("".join(log.readlines()[-30:]))
        raise
    print(f"client: ready in {ready:.2f} s, settle: {settled}, clean exit after {time.monotonic() - start:.2f} s")


def main(args):
    if args[:1] == ["--compare"] and len(args) == 3:
        return compare(args[1], args[2])
    if args == ["--loopback"]:  # for a namespace made with sudo, before the check gives its rights up
        return loopback_only()
    if args[:1] == ["--offline"]:
        loopback_only()
        args = args[1:]
    if len(args) < 5 or args[0] != "--out" or args[2] != "--":
        sys.exit(__doc__)
    run(args[3:], args[1])


main(sys.argv[1:])
