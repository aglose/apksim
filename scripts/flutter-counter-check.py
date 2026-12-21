#!/usr/bin/env python3
"""Check a running default Flutter 3.50 counter on apksim's default phone. Pass PORT and a writable screenshot directory."""
import socket
import sys
import time
from pathlib import Path

from crawl import read_png_rgba

port, directory = sys.argv[1:]
out = Path(directory).resolve()
out.mkdir(parents=True, exist_ok=True)
sock = socket.create_connection(("127.0.0.1", int(port)), timeout=20)
stream = sock.makefile("rw")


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
print("PASS: Flutter title, counter glyph change after tap, landscape redraw")
