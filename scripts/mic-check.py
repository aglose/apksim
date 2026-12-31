#!/usr/bin/env python3
"""An app's microphone hears what a program sends over `micwatch` (docs/internals/media.md "Microphone").

    scripts/mic-check.py [--engine apksim|art] [LAUNCHER]

On each engine, or the one named, testapks/mic-fixture records and shows the pitch and peak it heard in each second. No
sound device is needed."""
import argparse
import base64
import math
import pathlib
import re
import socket
import struct
import subprocess
import sys
import threading
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Beside this script where only the scripts are mounted (ci-smoke.sh), else in the checkout.
APK = next(p for p in (pathlib.Path("mic-fixture.apk"), ROOT / "testapks/mic-fixture/mic-fixture.apk") if p.exists())
RATE = 44100
failed = 0


class Device:
    def __init__(self, engine, mic):
        self.engine = engine
        self.process = subprocess.Popen(
            [args.launcher, "--engine", engine, "--headless", "--control", "auto", "--audio", "mute", "--fresh", "--data-slots", "mic" + mic,
             "--mic", mic, "--permissions", "grant", str(APK)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        log = []
        for line in self.process.stdout:
            log.append(line)
            if m := re.search(r"control port (\d+)", line):
                self.port = int(m[1])
                break
        else:
            raise RuntimeError("apksim did not start: " + "".join(log))
        threading.Thread(target=self.process.stdout.read, daemon=True).start()
        self.lines = self.connect()

    def connect(self):
        s = socket.create_connection(("127.0.0.1", self.port), 60)
        lines = s.makefile("rw", encoding="utf-8", newline="\n")
        lines.hang_up = lambda: s.shutdown(socket.SHUT_RDWR)
        return lines

    def __call__(self, command, lines=None):
        lines = lines or self.lines
        lines.write(command + "\n")
        lines.flush()
        return lines.readline().rstrip("\n")

    def check(self, what, right, got=""):
        global failed
        failed += not right
        print(("ok   " if right else "FAIL ") + f"{self.engine}: {what}" + (f": {got}" if got != "" else ""), flush=True)

    def record(self):
        """Presses the button. What it heard comes from heard()."""
        self.before = self.shown()
        self("tap-text Record")

    def shown(self):
        return re.search(r'text="([^"]*)" role="TextView"', self("nodes"))[1]

    def heard(self):
        """(pitch, peak) of each second."""
        until = time.time() + 15
        while (shown := self.shown()) == self.before and time.time() < until:
            time.sleep(0.1)
        return [(int(hz), int(peak)) for hz, peak in re.findall(r"(\d+) Hz peak (\d+)", shown)] if shown != self.before else []

    def quit(self):
        try:
            self("quit")
            self.process.wait(20)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


class Program:
    """One that has a sound for the microphone: a tone, a tenth of a second at a time."""

    def __init__(self, d):
        self.d, self.feed, self.said, self.at = d, d.connect(), [], 0
        d.check("micwatch", d("micwatch", self.feed) == "ok micwatch")
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        try:
            for line in self.feed:
                self.said.append(line.strip())
        except (OSError, ValueError):
            pass

    def wait(self, line):
        until = time.time() + 10
        while (not self.said or self.said[-1] != line) and time.time() < until:
            time.sleep(0.02)
        self.d.check(f"it is told: {line}", self.said[-1:] == [line], self.said)

    def say(self, line):
        self.feed.write(line + "\n")
        self.feed.flush()

    def tone(self, pitch, seconds, late=0):
        """Sends it as it would be spoken; with [late], one piece, and those due meanwhile, that much too late."""
        start = time.time()
        n = RATE // 10
        for i in range(round(seconds * 10)):
            time.sleep(max(0, start + i / 10 + (late if i == 12 else 0) - time.time()))
            tone = (round(9000 * math.sin(2 * math.pi * pitch * (self.at + k) / RATE)) for k in range(n))
            self.say(f"pcm {RATE} {base64.b64encode(struct.pack(f'<{n}h', *tone)).decode()}")
            self.at += n


def is_tone(second, pitch):
    """Not for a recording's first second, which begins before the program has heard of it."""
    return abs(second[0] - pitch) <= 5 and abs(second[1] - 9000) < 200


def live(d):
    a = Program(d)
    a.wait("mic idle")
    a.say("pcm 7999 AAAA")
    a.wait("error: micwatch: a rate of 8000 to 192000, not 7999")
    d.record()
    a.wait("mic recording")
    a.tone(700, 3.5, late=0.3)
    heard = d.heard()
    d.check("the app hears the tone, without a gap where a piece came 0.3 s late", len(heard) == 3 and all(is_tone(s, 700) for s in heard[1:]), heard)
    a.wait("mic idle")

    d.record()
    a.wait("mic recording")
    a.tone(700, 1.2)
    b = Program(d)
    b.wait("mic recording")
    b.tone(500, 2.5)
    heard = d.heard()
    d.check("a second program takes over", len(heard) == 3 and is_tone(heard[2], 500), heard)
    b.wait("mic idle")
    d.check("`mic` says so", d("mic") == "mic: live, but hears what a program sends (micwatch)", d("mic"))
    a.say("end")  # not its sound any more
    d.record()
    a.wait("mic recording")
    tone = struct.pack(f"<{RATE}h", *(round(9000 * math.sin(2 * math.pi * 700 * k / RATE)) for k in range(RATE)))
    for i in range(20):  # five seconds at once
        a.say(f"pcm {RATE} {base64.b64encode(tone[i % 4 * RATE // 2:(i % 4 + 1) * RATE // 2]).decode()}")
    a.say("end")
    time.sleep(0.5)
    b.tone(500, 2.5)
    heard = d.heard()
    d.check("also from one that sent ahead and ended", len(heard) == 3 and is_tone(heard[2], 500), heard)
    b.say("end")
    b.wait("mic idle")
    d.record()
    b.wait("mic recording")
    b.tone(500, 1.5)
    b.say("end")
    heard = d.heard()
    d.check("and the app hears silence after `end`", len(heard) == 3 and 450 < heard[0][0] < 505 and heard[2] == (0, 0), heard)
    d.check("`mic` is as it was", d("mic") == "mic: live", d("mic"))


def pattern(d):
    a = Program(d)
    a.wait("mic idle")
    d.record()
    a.wait("mic recording")
    a.tone(700, 0.3)
    time.sleep(1.9)  # says nothing, and only then ends
    a.say("end")
    heard = d.heard()
    d.check("what a program left out before its end is silence, not --mic's input", len(heard) == 3 and heard[1] == (0, 0) and heard[2][1] == 14000, heard)
    a.wait("mic idle")
    d.record()
    a.wait("mic recording")
    a.tone(700, 1.5)
    a.feed.hang_up()  # without `end`
    heard = d.heard()
    d.check("a program that goes away gives the microphone back to --mic", len(heard) == 3 and 650 < heard[0][0] < 705 and heard[2][1] == 14000, heard)


def none(d):
    said = d("micwatch")
    d.check("without a microphone it is refused", said.startswith("error: no microphone"), said)
    d.check("and the connection still takes commands", not d("nodes").startswith("error"))


def run(engine, mic, part):
    global failed
    try:
        d = Device(engine, mic)
        try:
            d("settle")
            part(d)
        finally:
            d.quit()
    except BaseException as e:  # a thread's own would be forgotten
        failed += 1
        print(f"FAIL {engine}: {part.__name__}: {e!r}", flush=True)


parser = argparse.ArgumentParser()
parser.add_argument("--engine", choices=("apksim", "art"))
parser.add_argument("launcher", nargs="?", default=str(ROOT / "apksim"))
args = parser.parse_args()
# Side by side: they mostly wait.
threads = [threading.Thread(target=run, args=(engine, mic, part)) for engine in ([args.engine] if args.engine else ["apksim", "art"])
           for mic, part in (("live", live), ("synthetic", pattern), ("off", none))]
for t in threads:
    t.start()
for t in threads:
    t.join()
print("mic-check:", "ok" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
