#!/usr/bin/env python3
"""An app's microphone hears what a program sends over `micwatch` (docs/internals/media.md "Microphone").

    scripts/mic-check.py [--engine apksim|art] [LAUNCHER]

On each engine, or the one named, testapks/mic-fixture records, with AudioRecord and with MediaRecorder, and shows the pitch and peak it heard in each second. No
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
    def __init__(self, engine, mic, slot, permissions="grant"):
        self.engine = engine
        self.process = subprocess.Popen(
            [args.launcher, "--engine", engine, "--headless", "--control", "auto", "--audio", "mute", "--fresh", "--data-slots", "mic" + slot,
             "--mic", mic, "--permissions", permissions, str(APK)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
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

    def record(self, button="Record"):
        """Presses the button. What it heard comes from heard()."""
        self.before = self.shown()
        self("tap-text " + button)

    def shown(self):
        return re.search(r'text="([^"]*)" role="TextView"', self("nodes"))[1]

    def after(self):
        """What the app shows once it has changed."""
        until = time.time() + 15
        while (shown := self.shown()) == self.before and time.time() < until:
            time.sleep(0.1)
        return shown

    def heard(self):
        """(pitch, peak) of each second."""
        shown = self.after()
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


def memo(d):
    """MediaRecorder, whose file the app decodes."""
    a = Program(d)
    a.wait("mic idle")
    d.record("Memo")
    a.wait("mic recording")
    a.tone(700, 1.5)
    d("tap-text Pause or go on")
    time.sleep(0.2)  # the button's press
    a.tone(300, 1)
    d("tap-text Pause or go on")
    time.sleep(0.2)
    a.tone(700, 1.5)
    d.record("End memo")
    heard = d.heard()
    d.check("getMaxAmplitude only begins to measure at first", d.before.endswith("memo, amplitude 0"), d.before)
    loudest = re.search(r"amplitude (\d+)", d.shown())
    # The first second has the encoder's lead-in, and the second the place where the pause was cut out.
    d.check("MediaRecorder records it, without what was said in its pause", len(heard) >= 2 and all(550 < hz < 720 and 8500 < peak < 12000 for hz, peak in heard[:3]), heard)
    d.check("and knows how loud it was", loudest and abs(int(loudest[1]) - 9000) < 200, loudest and loudest[1])
    a.wait("mic idle")
    d.record("Memo")
    a.wait("mic recording")
    d.check("process-death", d("process-death").startswith("ok"))  # the activity forgets its recorder
    a.wait("mic idle")
    d("settle")
    d.record("Memo")
    a.wait("mic recording")
    d.record("End memo")
    a.wait("mic idle")


def destroyed(d):
    """`process-death` destroys the old activities, and theirs is still the recorder that they stop then."""
    a = Program(d)
    a.wait("mic idle")
    d("tap-text Stop when destroyed")
    d.record("Memo")
    a.wait("mic recording")
    a.tone(700, 2.5)
    d("process-death")
    a.wait("mic idle")
    d("settle")
    d.check("after process-death an activity stops its MediaRecorder in onDestroy", d.shown() == "stopped when destroyed", d.shown())
    d.record("Read memo")
    heard = d.heard()
    d.check("and its file is whole", len(heard) >= 2 and 550 < heard[1][0] < 720, heard)

    d("tap-text Stop when destroyed")
    d.record("Memo")
    a.wait("mic recording")
    d("tap-text Open another")
    d("settle")
    d("process-death")
    a.wait("mic idle")
    d("settle")
    d.record("Memo")
    a.wait("mic recording")
    a.tone(500, 2.5)
    d.record("End memo")
    heard = d.heard()
    d.check("the one on top records to the same file as a covered one did", len(heard) >= 2 and 400 < heard[1][0] < 520, heard)
    d("back")
    d("settle")
    d.check("which stops its MediaRecorder when it is uncovered", d.shown() == "stopped when destroyed", d.shown())
    d.record("Read memo")
    again = d.heard()
    d.check("and leaves the file as it was", again == heard, again)


def kept(d):
    """A recorder that outlives its activity, as a service's does, does not touch the file of the one that takes its place."""
    for button in ("Memo", "Call", "Film") if d.engine == "apksim" or sys.platform == "darwin" else ("Memo", "Call"):  # ART's H.264 is a Mac's
        d.record(button)
        shown = d.after()
        if button == "Film" and "no H.264 encoder" in shown:
            print(f"skip {d.engine}: Film: no H.264 encoder here")
            continue
        d.check(f"{button}: it records", shown.endswith(("memo, amplitude 0", "film")), shown)
        time.sleep(0.5)
        d.record("Keep it")
        d.after()
        d("process-death")
        d("settle")
        d.record("File")
        d.check(f"{button}: process-death finishes its file", int(re.search(r"file of (\d+)", d.after())[1]) > 500, d.shown())
        d.record("Memo")
        d.after()
        time.sleep(1.2)
        d.record("End memo")
        d.after()
        d.record("File")
        before = d.after().partition(": ")[2]
        d.record("Stop kept")
        shown = d.after()
        d.check(f"{button}: the app can still use and stop it", shown.endswith("stopped the one kept"), shown)
        d.record("File")
        after = d.after().partition(": ")[2]
        d.check(f"{button}: which leaves the new one's file as it was", before == after and before.startswith("file of"), f"{before}; {after}")


def forgotten(d):
    """A recorder that is collected, and whose finalizer has not run yet, ends with the process too."""
    a = Program(d)
    a.wait("mic idle")
    d.record("Memo")
    a.wait("mic recording")
    d.record("Forget it")
    shown = d.after()
    d.check("a recorder is forgotten, and goes on until its finalizer runs", shown.endswith("forgotten") and a.said[-1] == "mic recording", f"{shown}; {a.said}")
    d("process-death")
    time.sleep(0.3)
    d.check("process-death ends it before that", a.said[-1] == "mic idle", a.said)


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
    silent_memo(d, "Call", "a call's sound is not the microphone's: MediaRecorder records silence")


def silent_memo(d, button, what):
    if d.engine == "art" and sys.platform != "darwin":
        return  # no AAC decoder
    d.record(button)
    d.after()  # it records now
    time.sleep(1.5)
    d.record("End memo")
    heard = d.heard()
    d.check(what, heard[:1] == [(0, 0)] and d.shown().endswith("amplitude 0"), d.shown())


def none(d):
    said = d("micwatch")
    d.check("without a microphone it is refused", said.startswith("error: no microphone"), said)
    d.check("and the connection still takes commands", not d("nodes").startswith("error"))
    silent_memo(d, "Memo", "and MediaRecorder records silence")


def refused(d):
    d.record()
    shown = d.after()
    d.check("without RECORD_AUDIO an AudioRecord has no microphone", shown.endswith("no microphone"), shown)
    d.record("Memo")
    shown = d.after()
    d.check("and MediaRecorder's setAudioSource throws", shown.endswith("setAudioSource failed."), shown)


def refused_none(d):
    d.record("Memo")
    shown = d.after()
    d.check("without RECORD_AUDIO and --mic MediaRecorder records", shown.endswith("memo, amplitude 0"), shown)


def run(engine, mic, part):
    global failed
    try:
        d = Device(engine, mic, part.__name__.replace("_", ""), "deny" if part in (refused, refused_none) else "grant")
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
           for mic, part in (("live", live), ("live", memo), ("live", destroyed), ("live", kept), ("live", forgotten), ("synthetic", pattern), ("off", none), ("live", refused), ("off", refused_none))
           if engine == "apksim" or part not in (memo, destroyed, forgotten)
           or part != forgotten and sys.platform == "darwin"]  # ART encodes AAC only on a Mac, and a recorder's turns there keep it
for t in threads:
    t.start()
for t in threads:
    t.join()
print("mic-check:", "ok" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
