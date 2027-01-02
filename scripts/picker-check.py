#!/usr/bin/env python3
"""Folders, files, saved files, shares and camera photos that the test app asks the system for, answered by `pick` and by hand.

Usage: picker-check.py ENGINE APP.apk      (ENGINE: art or apksim; starts an instance of its own, headless, about 20 s)

The same script on both engines. ci-smoke.sh runs the longer list of cases on the default engine in the Linux image.
"""
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
engine, app = sys.argv[1], Path(sys.argv[2]).resolve()


def run(folder, *options):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    log = open(folder / "log", "w+")
    proc = subprocess.Popen(["./apksim", "--engine", engine, "--headless", "--no-network", "--fresh",
                             *(["--jvm", "-Dapksim.picker=screen"] if engine == "apksim" else []),
                             "--camera", "fake", *options, "--control", str(port), str(app)],
                            cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, env=dict(os.environ, APKSIM_STANDBY="0"))
    return port, proc, log


class Device:
    def __init__(self, folder, *options):
        self.port, self.proc, self.log = run(folder, *options)
        until = time.time() + 60
        while "ok" not in self.drive("ping", check=False) and "pong" not in self.drive("ping", check=False):
            if time.time() > until or self.proc.poll() is not None:
                raise AssertionError("no instance:\n" + self.said()[-3000:])
            time.sleep(0.3)

    def said(self):
        self.log.flush()
        return Path(self.log.name).read_text(errors="replace")

    def drive(self, *commands, check=True):
        done = subprocess.run([sys.executable, ROOT / "scripts/drive.py", str(self.port), *commands], capture_output=True, text=True, timeout=60)
        if check and done.returncode:
            raise AssertionError((commands, done.stdout, done.stderr))
        return done.stdout

    def see(self, want, what, *commands):
        """want: in the commands' answers, or on the screen within 10 s."""
        out = "".join(self.drive(c) for c in commands) + self.drive("nodes")
        until = time.time() + 10
        while want not in out:
            if time.time() > until:
                raise AssertionError(f"{what}: no {want!r} in\n{out}\n{self.said()[-1500:]}")
            time.sleep(0.2)
            out = self.drive("nodes")
        print("ok:", what, flush=True)

    def close(self):
        self.drive("quit", check=False)
        try:
            self.proc.wait(20)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()


def documents(d, folder):
    ready = 'text="saved: none"'
    d.see(ready, "the screen", "open apksim://documents")
    d.see('text="Choose a folder"', "the chooser", "tap-text Pick a folder")
    d.see("is not on the device", "a folder that is not the device's", "pick /tmp/a")
    d.see("Android gives no app /sdcard/Download as a whole", "a folder no app gets", "pick /sdcard/Download")
    d.see('text="folder: #1 primary:My Trips has [], note hi"', "a folder with a space in its name, kept", "pick /sdcard/My Trips")
    d.see('text="/sdcard/My Trips"', "the chooser in the folder the app names", "tap-text Pick a folder")
    d.see('text="/sdcard"', "the folder above it", "tap-text ..")
    d.see('text="/sdcard/My Trips"', "a folder opened by hand, after a recreate", "tap-text My Trips", "wait 300", "recreate", "wait 500")
    d.see('text="folder: #2 primary:My Trips has [note.txt 2], note hi"', "the folder chosen in it", "tap-text Use this folder")
    d.see('text="saved: #1 primary:Download/trip report.txt = 7 bytes"', "a file under the suggested name", "tap-text Export report", "wait 300", "pick")
    d.see('text="Replace trip report.txt?"', "a name that is taken", "tap-text Export report", "wait 300", "tap-text Save")
    d.see('text="saved: #2 primary:Download/trip report.txt = 7 bytes"', "a file replaced", "tap-text Replace")
    d.see('text="saved: #3 primary:My Trips/new/a b.txt = 7 bytes"', "a file in a new folder", "tap-text Export report", "wait 300", "pick /sdcard/My Trips/new/a b.txt")
    d.see('text="saved: #4 cancelled"', "Back in the chooser", "tap-text Export report", "wait 300", "back")
    for n, name in enumerate(("a.txt", "b.txt"), 5):
        d.see(f'text="saved: #{n} primary:Documents/{name} = 7 bytes"', "a file to choose", "tap-text Export report", "wait 300", f"pick /sdcard/Documents/{name}")
    both = "pick /sdcard/Documents/a.txt /sdcard/Documents/b.txt"
    d.see('text="files: #1 2 files, 2 kept, 2 read, 2 allowed"', "two files, kept", "tap-text Pick files", "wait 300", both)
    d.see('text="files: #3 2 files, 2 kept, 2 read, 2 allowed"', "a second request while one waits: cancelled, the first answered", "tap-text Ask twice", "wait 300", both)
    d.see('text="files: #4 2 files, 2 kept, 2 read, 2 allowed"', "two photos kept from three offered",
          "tap-text Pick two photos", "wait 300", "pick /sdcard/Pictures/a.png /sdcard/Pictures/b.png /sdcard/Pictures/c.png")
    d.see('text="shared: #1 result 0"', "a share for a result", "tap-text Share report")
    d.see('text="shared: #2 result 0"', "a chooser with nothing to share", "tap-text Share nothing")
    d.see('text="from a thread: 50 of 50"', "shares off the main thread", "tap-text Share from a thread")
    until = time.time() + 10  # the ones without a result may end after those that have one
    while (shared := [len(re.findall(re.escape(f"[apksim] shared: {s}"), d.said())) for s in ("trip report words", "from a thread", "plain")]) != [1, 50, 150]:
        assert time.time() < until, f"1, 50 and 150 shares, not {shared}"
        time.sleep(0.2)
    d.see('text="View picture"', "a picture to view", "tap-text View picture", "wait 1000")
    until = time.time() + 10
    while True:
        said = d.said()
        viewed = re.findall(r"\[apksim\] viewed: image/png (.+)$", said, re.M)
        if len(viewed) >= 4:
            break
        assert time.time() < until, f"expected 4 viewed pictures, got {viewed}\n{said[-1500:]}"
        time.sleep(0.2)
    assert len(viewed) == 4, f"expected 4 viewed pictures, got {viewed}"
    photos_cmd = {p for p in viewed if p.endswith("/photo.command.png")}
    assert len(photos_cmd) == 2, f"expected 2 distinct photo.command.png copies, got {photos_cmd}"
    for picture in ("shared.png", "png.png"):
        assert any(p.endswith("/" + picture) for p in viewed), f"missing {picture} in {viewed}"
    d.see("no picker is waiting", "no request", "pick cancel")


def files(d, folder):
    d.see('text="Files"' if engine == "art" else 'text="Photos"', "the list of files", "back", "wait 500", "tap 515 1690", "wait 500", "tap-text Pick file")
    d.see('text="trip report.txt"', "a file of the device's")
    d.see('text="file: trip report.txt, 7 bytes"', "a file chosen by hand", "tap-text trip report.txt")
    d.see('text="file: cancelled"', "Back in the list", "tap-text Pick file", "wait 300", "back")
    plain = folder / "mac.txt"
    plain.write_text("eleven byte")
    if engine == "art" and sys.platform == "darwin":  # its sandbox reads only what is copied into the launch's own folder
        said = d.drive("tap-text Pick file", "wait 300", f"pick {plain}")
        inbox = re.search(r"copy it to (/\S+) and pick it there", said)
        assert inbox and "still waiting" in said, said
        shutil.copy(plain, inbox[1])
        plain = Path(inbox[1]) / plain.name
        d.drive("pick cancel")
    d.see('text="file: mac.txt, 11 bytes"', "a file of the Mac", "tap-text Pick file", "wait 300", f"pick {plain}")
    if engine == "art":  # the default engine keeps the first picker, and refuses the second
        d.see('text="files: none"', "another activity over the picker", "tap-text Pick file", "wait 300", "open apksim://documents")
        d.see('text="files: #1 2 files, 2 kept, 2 read, 2 allowed"', "its own picker, for a file of the Mac and one of the device's",
              "tap-text Pick files", "wait 300", f"pick {plain} /sdcard/Documents/a.txt")
        # What `adb shell apksim pick` sends: each of the files has to be the device's.
        for path in "/sdcard/Documents/a.txt /etc/hosts", "/sdcard/Documents/a.txt hosts":
            d.see("only /sdcard paths", "no file of the Mac over adb", "tap-text Pick files" if "/etc" in path else "wait 1", "wait 300", f"pick-device {path}")
        d.see('text="files: #2 1 files, 1 kept, 1 read, 1 allowed"', "but the device's", "pick-device /sdcard/Documents/a.txt")
        d.see('text="file: cancelled"', "the picker under it was cancelled", "back")


def camera(d, folder):
    for how, answer, want in (("file", "pick", "file 1080x1920, a picture"), ("thumbnail", "pick", "thumbnail 90x160, a picture"),
                              ("chooser", "pick", "chooser 90x160, a picture"), ("file", "tap-text Take photo", "file 1080x1920, a picture"), ("file", "tap-text Cancel", "cancelled"),
                              ("file", "pick cancel", "cancelled")):
        d.see('text="Camera"', "the camera", f"open apksim://camera?capture={how}")
        d.see(f'text="capture: {want}"', f"a photo ({how}), answered with {answer}", answer)


def camera_denied(d, folder):
    d.see('text="capture: SecurityException"', "a direct photo without permission", "open apksim://camera?capture=file")
    d.see('text="capture: cancelled"', "a photo through a chooser without permission", "open apksim://camera?capture=chooser")
    d.see('text="Stack 1: 0 taps"', "the app's own activity may handle the camera action", "open apksim://camera?capture=own")


with tempfile.TemporaryDirectory(prefix="apksim-picker-") as tmp:
    folder = Path(tmp).resolve()
    pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    photos = [arg for name in "abc" for arg in ("--sdcard-file", f"Pictures/{name}.png={pixel}")]
    for part, options in (((documents, files, camera_denied), photos), ((camera,), ("--permissions", "grant", "--activity", ".CameraActivity"))):
        device = Device(folder, *options)
        try:
            for check in part:
                check(device, folder)
        finally:
            device.close()
print(f"pickers on {engine}: passed")
