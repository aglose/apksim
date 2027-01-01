#!/usr/bin/env python3
"""An app's cameras see what a program sends over `camerawatch` (docs/internals/media.md "Camera").

    scripts/camera-check.py [--engine apksim|art] [LAUNCHER]

On each engine, or the one named, testapks/camera-feed-fixture looks through Camera2, the old android.hardware.Camera and the
camera app, and shows the mean colour it sees. With ffmpeg, scripts/webcam.py is run too, with a clip for a camera. No camera is needed."""
import argparse
import base64
import pathlib
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib

HERE = pathlib.Path(__file__).resolve().parent
# Beside this script where only the scripts are mounted (ci-smoke.sh), else in the checkout.
APK = next(p for p in (pathlib.Path("camera-feed-fixture.apk"), HERE.parent / "testapks/camera-feed-fixture/camera-feed-fixture.apk") if p.exists())
CLIP = (128, 64, 64)
RED, GREEN, BLUE, BLACK = (255, 0, 0), (0, 255, 0), (0, 0, 255), (0, 0, 0)
NO_CAMERA = "error: no camera (launch with --camera fake)"
SENT = ", but sees what a program sends (camerawatch)"
failed = 0


def png(colour, width=64, height=48):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + bytes(colour) * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Device:
    def __init__(self, engine, camera, slot):
        self.engine = engine
        self.process = subprocess.Popen(
            [args.launcher, "--engine", engine, "--headless", "--control", "auto", "--fresh", "--data-slots", "camera" + slot,
             "--camera", camera, "--permissions", "grant", str(APK)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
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

    def press(self, button):
        self("tap-text " + button)

    def shown(self):
        found = re.search(r'text="([^"]*)" role="TextView"', self("nodes"))
        return found[1] if found else ""  # another screen

    def sees(self, what, prefix, colour):
        """Waits until the app shows [colour], None for the test pattern's mix."""
        def right(shown):
            if not (m := re.fullmatch(re.escape(prefix) + " #(..)(..)(..)", shown)):
                return False
            seen = [int(c, 16) for c in m.groups()]
            return max(seen) - min(seen) < 60 < min(seen) if colour is None else all(abs(a - b) < 12 for a, b in zip(seen, colour))
        until = time.time() + 15
        while not right(shown := self.shown()) and time.time() < until:
            time.sleep(0.1)
        self.check(what, right(shown), shown)

    def quit(self):
        try:
            self("quit")
            self.process.wait(20)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


class Program:
    def __init__(self, d):
        self.d, self.feed, self.said = d, d.connect(), []
        d.check("camerawatch", d("camerawatch", self.feed) == "ok camerawatch")
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        try:
            for line in self.feed:
                self.said.append(line.strip())
        except (OSError, ValueError):
            pass
        self.said.append("(the connection ended)")

    def wait(self, line, what=None):
        """Until [line] is the last it was told, or with [what] the start of that."""
        def told():
            return bool(self.said) and (self.said[-1].startswith(line) if what else self.said[-1] == line)
        until = time.time() + 10
        while not told() and time.time() < until:
            time.sleep(0.02)
        self.d.check(what or f"it is told: {line}", told(), self.said[-1:])

    def say(self, line):
        self.feed.write(line + "\n")
        self.feed.flush()

    def show(self, colour, **size):
        self.say("frame " + base64.b64encode(png(colour, **size)).decode())


def live(d):
    a = Program(d)
    a.wait("camera idle")
    d.press("Back")
    a.wait("camera open back")
    d.sees("the app sees --camera's own picture at first", "camera 0", None)
    a.show(RED)
    d.sees("and then the program's", "camera 0", RED)
    a.show(BLUE, width=48, height=64)
    d.sees("and its next one, of another shape", "camera 0", BLUE)
    said = d("camera")
    d.check("`camera` says so", said.startswith("camera source pattern" + SENT), said)
    for wrong, why in (("frame AAAA", "not a JPEG or PNG picture"), ("frame ?", "not Base64"), ("hello", "it takes `frame BASE64` and `end`")):
        a.say(wrong)
        a.wait("error: camerawatch: " + why, f"`{wrong}` is refused")
    a.show(RED, width=5000, height=4000)
    a.wait("error: camerawatch: a picture of at most 16777216 pixels, not 5000x4000")
    a.say("frame " + "A" * (23 << 20))
    a.wait("error: camerawatch: a picture of at most 16777216 bytes")
    d.sees("and the last right one stays", "camera 0", BLUE)
    d.press("Front")
    a.wait("camera open front")
    d.sees("the front camera sees it too", "camera 1", BLUE)
    d.press("Old")
    a.wait("camera open back")
    d.sees("and android.hardware.Camera", "old camera", BLUE)
    d("camera off")
    a.wait("camera idle")
    d.sees("`camera off` is black, also with a program's picture", "old camera", BLACK)
    d("camera pattern")
    a.wait("camera open back")
    d.sees("which is back after it", "old camera", BLUE)
    b = Program(d)
    b.wait("camera open back")
    b.show(GREEN)
    d.sees("a second program takes over", "old camera", GREEN)
    a.say("end")
    time.sleep(0.3)
    d.sees("and the first one's `end` is not its end", "old camera", GREEN)
    b.say("end")
    d.sees("after its own the app sees --camera's picture again", "old camera", None)
    said = d("camera")
    d.check("and `camera` says so", said.startswith("camera source pattern, "), said)
    b.show(RED)
    d.sees("it can go on", "old camera", RED)
    b.feed.hang_up()
    d.sees("a program that goes away gives the cameras back", "old camera", None)
    d.press("Close")
    a.wait("camera idle")
    a.show(GREEN)
    until = time.time() + 5
    while SENT not in d("camera") and time.time() < until:
        time.sleep(0.05)
    d.press("Photo")
    d("settle")
    d("tap-text Take photo")
    d.sees("the camera app's photo is the program's picture", "photo", GREEN)
    d("restart")
    d("settle")
    d.press("Back")
    a.wait("camera open back")
    d.sees("the program stays through a restart", "camera 0", GREEN)


def early(d):
    """From before the app is up, when only the control port is there."""
    a = Program(d)
    a.show(GREEN)
    a.wait("camera idle")
    d("settle")
    d.press("Back")
    d.sees("a picture sent before the app was up is seen", "camera 0", GREEN)


def webcam(d):
    with tempfile.TemporaryDirectory() as folder:
        clip = pathlib.Path(folder, "clip.mkv")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=0x804040:s=1280x720:r=30:d=2,noise=alls=60:allf=t", "-c:v", "mjpeg", "-q:v", "2", str(clip)], check=True)
        helper = subprocess.Popen([sys.executable, str(HERE / "webcam.py"), str(d.port), "--file", str(clip)], stderr=subprocess.PIPE, text=True)
        try:
            def said(line):
                got = helper.stderr.readline().strip()
                d.check(f"webcam.py: {line}", got == "webcam: " + line, got)
            said("waiting for the app to open a camera")
            said("not filming")
            d.press("Back")
            said("filming")
            d.sees("the app sees what webcam.py films", "camera 0", CLIP)
            time.sleep(1)  # as much as ffmpeg can send
            d.press("Close")
            said("not filming")
            until = time.time() + 5  # what ffmpeg filmed before is read first
            while SENT in (now := d("camera")) and time.time() < until:
                time.sleep(0.05)
            d.check("and nothing once it closed the camera", SENT not in now, now)
            d.press("Old")
            said("filming")
            d.sees("and again when it opens one", "old camera", CLIP)
            d.quit()
            d.check("webcam.py ends with the app", helper.wait(10) == 0)
        finally:
            helper.kill()


def none(d):
    said = d("camerawatch")
    d.check("without --camera it is refused", said == NO_CAMERA, said)
    d.check("and the connection still takes commands", not d("nodes").startswith("error"))


def run(engine, camera, part):
    global failed
    try:
        d = Device(engine, camera, part.__name__)
        try:
            if part is not early:
                d("settle")
            part(d)
        finally:
            d.quit()
    except BaseException as e:  # a thread's own would be forgotten
        failed += 1
        print(f"FAIL {engine}: {part.__name__}: {e!r}", flush=True)


parser = argparse.ArgumentParser()
parser.add_argument("--engine", choices=("apksim", "art"))
parser.add_argument("launcher", nargs="?", default=str(HERE.parent / "apksim"))
args = parser.parse_args()
parts = [("fake", live), ("fake", early), ("off", none)]
if shutil.which("ffmpeg"):
    parts.append(("fake", webcam))
else:
    print("skip: webcam.py, without ffmpeg")
# Side by side: they mostly wait.
threads = [threading.Thread(target=run, args=(engine, camera, part)) for engine in ([args.engine] if args.engine else ["apksim", "art"]) for camera, part in parts]
for t in threads:
    t.start()
for t in threads:
    t.join()
print("camera-check:", "ok" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
