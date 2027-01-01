#!/usr/bin/env python3
"""A program hears what an app does with BLE peripherals, and answers for its own, over `blewatch` (docs/ble.md).

    scripts/blewatch-check.py [--engine apksim|art] [LAUNCHER]

On each engine, or the one named, testapks/ble-feed-fixture connects to a peripheral of this check's, reads, writes and
subscribes, and shows what it was told. scripts/ble-bridge.py is run too, with a stand-in for bleak. No Bluetooth is needed."""
import argparse
import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
# Beside this script where only the scripts are mounted (ci-smoke.sh), else in the checkout.
APK = next(p for p in (pathlib.Path("ble-feed-fixture.apk"), HERE.parent / "testapks/ble-feed-fixture/ble-feed-fixture.apk") if p.exists())
OWN = "C0:00:00:00:00:01"
failed = 0

# What ble-bridge.py uses of bleak, with one peripheral named "Real" whose characteristic FFF1 refuses a write of 0102.
BLEAK = '''
import asyncio, types
from . import exc
U = "0000%s-0000-1000-8000-00805f9b34fb"
device = types.SimpleNamespace(address="12345678-ABCD-0000-0000-000000000000", name="Real")
ad = types.SimpleNamespace(local_name="Real", service_uuids=[U % "fff0"], manufacturer_data={89: b"\\x01"}, service_data={}, tx_power=None, rssi=-40)
class BleakScanner:
    async def discover(seconds, return_adv): return {device.address: (device, ad)}
    async def find_device_by_address(address, timeout): return device
class BleakClient:
    mtu_size = 100
    def __init__(self, device, disconnected_callback):
        value = types.SimpleNamespace(uuid=U % "fff1", handle=3, properties=["read", "write", "write-without-response", "notify"], max_write_without_response_size=97,
            descriptors=[types.SimpleNamespace(uuid=U % "2902", handle=4), types.SimpleNamespace(uuid=U % "2901", handle=5)])
        self.services = [types.SimpleNamespace(uuid=U % "fff0", characteristics=[value])]
        self.value, self.gone = b"\\xca\\xfe", disconnected_callback
    async def connect(self): print("connect", flush=True)
    async def disconnect(self): print("disconnect", flush=True)
    async def read_gatt_descriptor(self, handle): assert handle == 5; return bytearray(b"Hi")
    async def read_gatt_char(self, c): return bytearray(self.value)
    async def write_gatt_char(self, c, data, response):
        if response: raise exc.Refused()
        self.value = data
        self.heard(c, bytearray(data))
        if data == b"\\x03": asyncio.get_running_loop().call_later(3, self.gone, self)
    async def start_notify(self, c, heard): self.heard = heard; print("notify", flush=True); heard(c, bytearray(b"\\x07"))
    async def stop_notify(self, c): print("quiet", flush=True)
'''
EXC = '''
class BleakError(Exception): pass
class Refused(BleakError): code = 3
'''


def peripheral(address, value="AA"):
    return json.dumps({"address": address, "name": "Own", "mtu": 100, "advertisement": {"serviceUuids": ["FFF0"]}, "services": [
        {"uuid": "FFF0", "characteristics": [{"uuid": "FFF1", "properties": ["read", "write", "write-no-response", "notify"], "value": value}]}]})


class Device:
    def __init__(self, engine, slot):
        self.engine = engine
        self.process = subprocess.Popen(
            [args.launcher, "--engine", engine, "--headless", "--control", "auto", "--fresh", "--data-slots", "blewatch" + slot, "--permissions", "grant", str(APK)],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        log = []
        for line in self.process.stdout:
            log.append(line)
            if m := re.search(r"control port (\d+)", line):
                self.port = int(m[1])
                break
        else:
            raise RuntimeError("apksim did not start: " + "".join(log))
        threading.Thread(target=lambda: log.extend(self.process.stdout), daemon=True).start()
        self.log = log
        self.lines = self.connect()
        self.count = 0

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
        return re.findall(r'text="([^"]*)" role="TextView"', self("nodes"))

    def says(self, what, line, seconds=10):
        """Waits until the app shows [line] as the next thing it was told."""
        self.count += 1
        want, until = f"{self.count} {line}", time.time() + seconds
        while want not in (shown := self.shown()) and time.time() < until:
            time.sleep(0.05)
        self.check(what, want in shown, shown)

    def hears(self, line):
        until = time.time() + 10
        while line not in (shown := self.shown()) and time.time() < until:
            time.sleep(0.05)
        self.check("it is notified", line in shown, shown)

    def quiet(self, what):
        """The app is told nothing more for a moment."""
        before = self.shown()
        time.sleep(0.5)
        self.check(what, self.shown() == before, self.shown())

    def quit(self):
        try:
            self("quit")
            self.process.wait(20)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


class Program:
    def __init__(self, d):
        self.d, self.feed, self.said, self.read = d, d.connect(), [], 0
        d.check("blewatch", d("blewatch", self.feed) == "ok blewatch")
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        try:
            for line in self.feed:
                self.said.append(line.strip())
        except (OSError, ValueError):
            pass
        self.said.append("(the connection ended)")

    def hears(self, *lines):
        """Exactly these next."""
        until = time.time() + 10
        while len(self.said) < self.read + len(lines) and time.time() < until:
            time.sleep(0.02)
        got = self.said[self.read:self.read + len(lines)]
        self.read += len(lines)
        self.d.check("it is told: " + "; ".join(lines), got == list(lines), "" if got == list(lines) else got)

    def say(self, line):
        self.feed.write(line + "\n")
        self.feed.flush()


def own(d):
    """A program's own peripheral, and another program that only listens."""
    a, b = Program(d), Program(d)
    a.say("add " + peripheral(OWN))
    a.hears(f"ble {OWN} added")
    d.press("Connect")
    a.hears(f"ble {OWN} connected")
    d.says("the app finds and connects to it", "connected 1")
    d.press("Mtu")
    a.hears(f"ble {OWN} mtu 100")
    d.says("its MTU is the program's", "mtu 100 0")
    d.press("Read")
    a.hears(f"ask 1 {OWN} read FFF1")
    d.quiet("the app waits for the program's answer")
    d.press("Again")
    d.quiet("also after another connect()")
    a.say("answer 1 CAFE")
    d.says("and reads it", "read CAFE 0")
    a.hears(f"ble {OWN} read FFF1 CAFE")
    d.press("Read")
    a.hears(f"ask 2 {OWN} read FFF1")
    a.say("refuse 2 129")
    d.says("a refusal is the app's status", "read - 129")
    a.hears(f"ble {OWN} read FFF1 refused 129")
    d.press("Write")
    a.hears(f"ask 3 {OWN} write FFF1 0102")
    a.say("refuse 3 0x80")
    d.says("a write is refused too", "wrote 128")
    said = d("ble")
    d.check("and is not its value", "0102" not in said, said)
    a.hears(f"ble {OWN} write FFF1 0102 refused 128")
    d.press("Write")
    a.hears(f"ask 4 {OWN} write FFF1 0102")
    a.say("answer 4 -")
    d.says("or taken", "wrote 0")
    a.hears(f"ble {OWN} write FFF1 0102")
    said = d("ble")
    d.check("`ble` shows it", "FFF1=0102" in said, said)
    d.press("Send")
    a.hears(f"ask 5 {OWN} write-no-response FFF1 03")
    a.say("answer 5 -")
    d.says("without a response", "wrote 0")
    a.hears(f"ble {OWN} write-no-response FFF1 03")
    d.press("Follow")
    a.hears(f"ask 6 {OWN} subscribe FFF1 notify")
    a.say("refuse 6 129")
    d.says("a subscription is refused", "subscribed 129")
    a.hears(f"ble {OWN} subscribe FFF1 notify refused 129")
    a.say(f"notify {OWN} FFF1 01")
    d.quiet("so the app is not notified")
    d.press("Follow")
    a.hears(f"ask 7 {OWN} subscribe FFF1 notify")
    a.say("answer 7 -")
    d.says("or taken", "subscribed 0")
    a.hears(f"ble {OWN} subscribe FFF1 notify")
    a.say(f"notify {OWN} FFF1 0203")
    d.hears("heard 0203")
    d.press("Ignore")
    a.hears(f"ask 8 {OWN} subscribe FFF1 off")
    a.say("answer 8 -")
    d.says("and ended", "subscribed 0")
    a.hears(f"ble {OWN} subscribe FFF1 off")
    # The framework asks twice more after these two statuses. A refusal tells the app only at the third.
    ask = 9
    for button, what, status, told in (("Read", "read FFF1", 5, "read - 5"), ("Write", "write FFF1 0102", 15, "wrote 15")):
        d.press(button)
        for left in (2, 1, 0):
            if left == 1:  # it writes again with the characteristic's own write type, whatever the app asked for
                what = what.replace("write ", "write-no-response ")
            a.hears(f"ask {ask} {OWN} {what}")
            if left == 0:
                d.quiet(f"{what}: the app is not told of the first two refusals with {status}")
            a.say(f"refuse {ask} {status}")
            a.hears(f"ble {OWN} {what} refused {status}")
            ask += 1
        d.says(f"{what}: it is told of the third", told)
    d.press("Read")
    a.hears(f"ask 15 {OWN} read FFF1")
    a.say("refuse 15 5")
    a.hears(f"ble {OWN} read FFF1 refused 5", f"ask 16 {OWN} read FFF1")
    a.say("answer 16 BEEF")
    a.hears(f"ble {OWN} read FFF1 BEEF")
    d.says("an answer to the second question is the app's", "read BEEF 0")
    for wrong, why in (("answer 8 -", "nothing waits for 8"), ("answer 9", "it is `answer ID HEX`, with - for no bytes"), ("refuse 1 0", "a GATT status is 1 to 255, not 0"),
                       ("answer x 0G", "not a number or hex: x 0G"), ("answer 1 " + "00" * 513, "a value of at most 512 bytes, not 513"),
                       ("bond", "it takes `answer ID HEX`, `refuse ID STATUS` and the `ble` command's add, remove, rssi, notify, set, disconnect")):
        a.say(wrong)
        a.hears("error: blewatch: " + why)
    for wrong in ("add {", f"notify {OWN} FFF2 00", "add " + "{" * (1 << 20)):
        a.say(wrong)
        until = time.time() + 10
        while len(a.said) == a.read and time.time() < until:
            time.sleep(0.02)
        d.check(f"`{wrong[:30]}` is refused", a.said[a.read:][:1] != [] and a.said[a.read].startswith("error: blewatch: "), a.said[a.read:])
        a.read += 1
    told = [line for line in a.said if line.startswith("ble ")]
    until = time.time() + 5
    while len(b.said) < len(told) and time.time() < until:
        time.sleep(0.02)
    d.check("the other program heard the same, and was asked nothing", b.said == told, "" if b.said == told else b.said)
    b.feed.hang_up()
    d.press("Read")
    a.hears(f"ask 17 {OWN} read FFF1")
    a.feed.hang_up()
    d.says("a program that goes takes its peripheral along", "disconnected 8")
    said = d("ble")
    d.check("and `ble` has none", said.startswith("no peripherals"), said)


def scripted(d):
    """One that apksim answers for, as before; a program hears of it all the same."""
    a = Program(d)
    path = pathlib.Path(scratch, "own.json")
    path.write_text(peripheral(OWN))
    said = d(f"ble add {path}") if d.engine == "apksim" else d("ble add " + peripheral(OWN))
    d.check("ble add", said.startswith("ok"), said)
    a.hears(f"ble {OWN} added")
    d.press("Leave")
    d.says("", "left")
    d.press("Connect")
    a.hears(f"ble {OWN} connected")
    d.says("the app connects to a scripted one", "connected 1")
    for button, app, program in (("Read", "read AA 0", "read FFF1 AA"), ("Write", "wrote 0", "write FFF1 0102"), ("Send", "wrote 0", "write-no-response FFF1 03"),
                                 ("Follow", "subscribed 0", "subscribe FFF1 notify")):
        d.press(button)
        d.says(button, app)
        a.hears(f"ble {OWN} {program}")
    a.say(f"disconnect {OWN}")
    a.hears(f"ble {OWN} disconnected")
    d.says("the program can hang up", "disconnected 19")
    d.press("Leave")
    d.says("", "left")
    a.say("remove all")
    a.hears(f"ble {OWN} removed")
    a.say("add " + json.dumps(json.loads(peripheral(OWN)) | {"name": "Two  words"}))
    a.hears(f"ble {OWN} added")
    said = d("ble")
    d.check("a name is kept as it is", '"Two  words"' in said, said)
    a.feed.hang_up()


def silent(d):
    """A program that never answers: the link is given up after 30 s, as the specification says."""
    a = Program(d)
    a.say("add " + peripheral(OWN))
    a.hears(f"ble {OWN} added")
    d.press("Connect")
    a.hears(f"ble {OWN} connected")
    d.says("", "connected 1")
    began = time.time()
    d.press("Read")
    a.hears(f"ask 1 {OWN} read FFF1")
    d.says("no answer ends the link", "disconnected 8", 40)
    took = time.time() - began
    d.check("after 30 s", 28 < took < 36, f"{took:.1f} s")
    a.hears(f"ble {OWN} disconnected")
    a.say("answer 1 00")
    a.hears("error: blewatch: nothing waits for 1")
    a.feed.hang_up()


def bridge(d):
    """scripts/ble-bridge.py with a stand-in for bleak."""
    stand = pathlib.Path(scratch, "bleak")
    stand.mkdir(exist_ok=True)
    (stand / "__init__.py").write_text(BLEAK)
    (stand / "exc.py").write_text(EXC)
    log = pathlib.Path(scratch, "bridge.log")
    with open(log, "w") as out:
        p = subprocess.Popen([sys.executable, str(HERE / "ble-bridge.py"), "Real", str(d.port)], stdout=out, stderr=out, env=os.environ | {"PYTHONPATH": scratch})

    def logged(line):
        until = time.time() + 10
        while line not in log.read_text() and time.time() < until:
            time.sleep(0.05)
        d.check(f"ble-bridge: {line}", line in log.read_text(), "" if line in log.read_text() else log.read_text())
    try:
        logged("with 1 characteristics")
        d.press("Connect")
        d.says("the app connects to the bridged one", "connected 1")
        d.press("Mtu")
        d.says("its MTU", "mtu 100 0")
        d.press("Read")
        d.says("the app reads what the real one has", "read CAFE 0")
        d.press("Write")
        d.says("its refusal is the app's", "wrote 3")
        d.press("Follow")
        d.says("the app subscribes", "subscribed 0")
        d.hears("heard 07")  # which the real one sent before the subscription was answered
        d.press("Send")
        d.says("the app writes", "wrote 0")
        d.hears("heard 03")
        d.says("the real one goes out of range", "disconnected 8")
        logged("went away")
        d.press("Leave")
        d.says("", "left")
        d.press("Connect")
        d.says("and comes back", "connected 1")
        p.terminate()
        p.wait(10)
        d.says("the bridge ends", "disconnected 8")
        d.press("Leave")
        d.says("", "left")
    finally:
        if p.poll() is None:
            p.kill()


def run(engine, slot, *parts):
    global failed
    try:
        d = Device(engine, slot)
        try:
            for part in parts:
                part(d)
        finally:
            d.quit()
    except Exception as e:
        failed += 1
        print(f"FAIL {engine}: {e!r}", flush=True)


def main(engine):
    waits = threading.Thread(target=run, args=(engine, "2", silent))  # half a minute, mostly of waiting
    waits.start()
    run(engine, "1", own, scripted, bridge)
    waits.join()


parser = argparse.ArgumentParser()
parser.add_argument("--engine", choices=("apksim", "art"))
parser.add_argument("launcher", nargs="?", default=str(HERE.parent / "apksim"))
args = parser.parse_args()
with tempfile.TemporaryDirectory() as scratch:
    for engine in [args.engine] if args.engine else ["apksim", "art"]:
        main(engine)
print("blewatch-check: " + (f"{failed} failed" if failed else "ok"))
sys.exit(failed > 0)
