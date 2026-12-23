#!/usr/bin/env python3
"""Launch a stock Flutter 3.50 release counter on Apple Silicon and check its software frames."""
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

from crawl import read_png_rgba

ROOT = Path(__file__).resolve().parents[1]


def check(stream, out):
    def command(line):
        print(line, file=stream, flush=True)
        answer = stream.readline().strip()
        if not answer.startswith("ok"):
            sys.exit(f"{line}: {answer or 'disconnected'}")


    def shot(name):
        path = out / (name + ".png")
        time.sleep(0.8)
        command("shot " + str(path))
        return read_png_rgba(path)


    def ink(frame, x, y, w, h):
        return {(i, j) for j, row in enumerate(frame[2][y:y+h])
                for i, value in enumerate(row[4*x:4*(x+w):4]) if value < 140}


    deadline = time.monotonic() + 20
    before = shot("before")
    while time.monotonic() < deadline and len(ink(before, 20, 60, 650, 90)) < 400:
        before = shot("before")
    if before[:2] != (822, 1782) or len(ink(before, 20, 60, 650, 90)) < 400:
        sys.exit("Expected a portrait phone with a rendered Flutter title")
    command("tap 734 1650")
    after = shot("after")
    zero, one = (ink(frame, 370, 955, 82, 80) for frame in (before, after))
    if min(len(zero), len(one)) < 50 or len(zero ^ one) < 100:
        sys.exit("Counter glyph missing or unchanged after tap")
    command("rotate")
    landscape = shot("landscape")
    if landscape[:2] != (1782, 822) or len(ink(landscape, 850, 470, 82, 95)) < 50:
        sys.exit("Missing landscape counter after rotation")


def run(apk, out):
    # No installed ANGLE or other running instance should be able to make this pass.
    log = out / "counter.log"
    args = [str(ROOT / "apksim"), "--fresh", "--headless", "--no-network", "--gles", "off",
            "--control", "auto", str(apk)]
    with log.open("w") as output:
        process = subprocess.Popen(args, env=dict(os.environ, APKSIM_FLUTTER_SOFTWARE="1"),
                                   stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 60
            while process.poll() is None and time.monotonic() < deadline:
                text = log.read_text(errors="replace")
                port = re.search(r"^\[apksim\] control port (\d+)$", text, re.M)
                if port and "[apksim] Flutter software rendering enabled" in text and "[apksim] first-frame" in text:
                    break
                time.sleep(0.1)
            else:
                sys.exit("No software frame before exit or timeout. See " + str(log))
            with socket.create_connection(("127.0.0.1", int(port[1])), timeout=20) as sock, sock.makefile("rw") as stream:
                try:
                    check(stream, out)
                finally:
                    print("quit", file=stream, flush=True)
            if process.wait(timeout=15):
                sys.exit("Counter exited abnormally. See " + str(log))
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=10)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 scripts/flutter-counter-check.py app-release.apk")
    directory = Path(tempfile.mkdtemp(prefix="apksim-counter-"))
    print("Counter log and screenshots in", directory, flush=True)
    run(Path(sys.argv[1]).resolve(), directory)
    print("PASS: Flutter title, counter glyph change after tap, landscape redraw")
