#!/usr/bin/env python3
"""A real Bluetooth LE peripheral, through this computer's Bluetooth, for an app in apksim (docs/ble.md).

  scripts/ble-bridge.py --list                   the peripherals near this computer
  scripts/ble-bridge.py 'My sensor' [PORT]       one of them, by name or address, in the instance with that control port, or the only one running
  scripts/ble-bridge.py A B --port 7400          several

It connects to those named here and no others, and the app finds them in a scan as it would on a phone. What the app reads,
writes and subscribes to goes to the real one, and the app gets what that answers. apksim itself opens no radio: this program
does, and speaks for the peripheral over `blewatch`. It needs Python's bleak (pip install bleak). On a Mac the terminal asks for the
Bluetooth permission the first time; started from a program that may not ask (an agent's shell, say), macOS ends it without a word,
with exit 134: start it in Terminal. Ctrl-C ends it, and takes the peripherals out of the app's range."""
import argparse
import asyncio
import hashlib
import json
import os
import re
import signal
import sys

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))

PROPERTIES = {"broadcast": "broadcast", "read": "read", "write-without-response": "write-no-response", "write": "write",
              "notify": "notify", "indicate": "indicate", "authenticated-signed-writes": "signed-write"}
CCC = "00002902-0000-1000-8000-00805f9b34fb"
BASE = "-0000-1000-8000-00805f9b34fb"
GATT_ERROR = 133
PATIENCE = 25  # seconds for the real one to answer: apksim gives up the link after 30


def problem(text):
    sys.exit("ble-bridge: " + text)


def note(text):
    print("ble-bridge: " + text, file=sys.stderr, flush=True)


def short(uuid):
    """As apksim writes a UUID: four digits for one of the Bluetooth base UUID."""
    uuid = uuid.lower()
    return uuid[4:8].upper() if uuid.startswith("0000") and uuid.endswith(BASE) else uuid


def address(device):
    """A Mac names a peripheral by a UUID of its own in place of its address: the app gets a random static one, always the same."""
    if re.fullmatch(r"([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}", device.address):
        return device.address.upper()
    made = bytearray(hashlib.sha256(device.address.encode()).digest()[:6])
    made[0] |= 0xC0
    return ":".join(f"{b:02X}" for b in made)


def status(error):
    """The GATT status the real one refused with, where the system tells it."""
    code = getattr(error, "code", None)
    code = getattr(code, "value", code)
    return code if isinstance(code, int) and 0 < code < 256 else GATT_ERROR


class Instance:
    """apksim's side of the bridge: `blewatch` on its control port."""

    async def connect(self, port):
        try:
            self.lines, self.out = await asyncio.open_connection("127.0.0.1", port, limit=1 << 21)
        except OSError as e:
            problem(f"port {port}: {e.strerror or e}")
        token = os.environ.get("APKSIM_CONTROL_TOKEN_FILE")
        if token:
            with open(token) as f:
                await self.command("auth " + f.read().strip(), "ok")
        await self.command("blewatch", "ok blewatch")

    async def command(self, line, right):
        self.say(line)
        answer = (await self.lines.readline()).decode().strip()
        if answer != right:
            problem(answer.removeprefix("error: ") or "the instance hung up")

    def say(self, line):
        self.out.write(line.encode() + b"\n")


class Peripheral:
    def __init__(self, bleak, instance, device, advertisement):
        self.bleak, self.instance, self.device, self.ad = bleak, instance, device, advertisement
        self.address = address(device)
        self.name = advertisement.local_name or device.name or device.address
        self.gone = asyncio.Event()
        self.characteristics, self.client, self.answers = {}, None, set()
        self.following, self.earlier, self.held = set(), set(), {}

    async def connect(self):
        self.turn = asyncio.Lock()  # one request at a time, in order
        self.gone.clear()
        self.following.clear()
        self.earlier.clear()
        self.held.clear()
        client = self.bleak.BleakClient(self.device, disconnected_callback=lambda _: self.gone.set())
        await client.connect()
        self.client = client
        try:
            described = await self.describe(client)
        except BaseException:
            await client.disconnect()
            raise
        self.instance.say("add " + json.dumps(described))

    async def describe(self, client):
        """The peripheral as `ble add` takes it. Values are left out, as the app's reads go to the real one."""
        self.characteristics, services, mtu = {}, [], client.mtu_size
        for service in client.services:
            listed = []
            for c in service.characteristics:
                if short(c.uuid) in self.characteristics:
                    note(f"{self.name}: a second characteristic {short(c.uuid)} is left out, as apksim tells them apart by UUID")
                    continue
                self.characteristics[short(c.uuid)] = c
                descriptors = []
                for d in c.descriptors:
                    if d.uuid.lower() == CCC:
                        continue  # apksim adds it, and asks here for what the app writes to it
                    try:
                        value = bytes(await client.read_gatt_descriptor(d.handle)).hex()
                    except self.bleak.exc.BleakError:
                        value = ""
                    descriptors.append({"uuid": d.uuid, "value": value})
                if "write-without-response" in c.properties:
                    mtu = max(mtu, c.max_write_without_response_size + 3)  # Linux knows no other
                listed.append({"uuid": c.uuid, "properties": [PROPERTIES[p] for p in c.properties if p in PROPERTIES], "descriptors": descriptors})
            services.append({"uuid": service.uuid, "characteristics": listed})
        ad = {"serviceUuids": list(self.ad.service_uuids),
              "manufacturerData": {f"0x{company:04X}": bytes(data).hex() for company, data in self.ad.manufacturer_data.items()},
              "serviceData": {uuid: bytes(data).hex() for uuid, data in self.ad.service_data.items()}}
        described = {"address": self.address, "name": self.name, "rssi": self.ad.rssi, "mtu": min(517, max(23, mtu)), "advertisement": ad, "services": services}
        if self.ad.tx_power is not None:
            described["txPower"] = self.ad.tx_power
        return described

    async def answer(self, number, what, name, value=""):
        """The app's request, from the real one."""
        task = asyncio.current_task()
        self.answers.add(task)
        task.add_done_callback(self.answers.discard)
        async with self.turn:
            try:
                got = await asyncio.wait_for(self.ask(what, name, value), PATIENCE)
            except Exception as e:  # whatever it is, the app waits for an answer
                note(f"{self.name}: {what} {name}: {e or type(e).__name__}")
                self.instance.say(f"refuse {number} {status(e)}")
            else:
                self.instance.say(f"answer {number} {got.hex() or '-'}")
            for data in self.held.pop(name, []):
                self.heard(name, data)

    async def ask(self, what, name, value):
        c = self.characteristics[name]
        if what == "read":
            return bytes(await self.client.read_gatt_char(c))
        if what in ("write", "write-no-response"):
            await self.client.write_gatt_char(c, b"" if value == "-" else bytes.fromhex(value), response=what == "write")
        elif what == "subscribe":
            await self.follow(c, name, value != "off")
        else:
            raise ValueError("unknown request " + what)
        return b""

    def heard(self, name, data):
        if name in self.held:
            self.held[name].append(data)
        else:
            self.instance.say(f"notify {self.address} {name} {bytes(data).hex() or '-'}")

    def left(self):
        """The app's connection ended. What it followed is followed on, as a bonded app does not ask again; one that asks gets a new start."""
        self.earlier = set(self.following)

    async def follow(self, c, name, on):
        if name in self.earlier:
            self.earlier.discard(name)
            await self.client.stop_notify(c)
            self.following.discard(name)
        if on and name not in self.following:
            self.held[name] = []  # until the app's subscription is answered: apksim passes on none before that
            await self.client.start_notify(c, lambda _, data: self.heard(name, data))
            self.following.add(name)
        elif not on and name in self.following:
            await self.client.stop_notify(c)
            self.following.discard(name)

    async def stay(self):
        """Connected for as long as this program runs: a peripheral that left the real range left the app's too."""
        again = False
        while True:
            try:
                if again:
                    self.device = await self.bleak.BleakScanner.find_device_by_address(self.device.address, 10) or self.device
                again = True
                await self.connect()
                note(f"{self.name} is {self.address} in the app, with {len(self.characteristics)} characteristics")
                await self.gone.wait()
                note(f"{self.name} went away")
                self.instance.say("remove " + self.address)
                for task in list(self.answers):  # for a link that is no more
                    task.cancel()
            except Exception as e:  # what the system's Bluetooth throws varies
                note(f"{self.name}: {e or type(e).__name__}; trying again")
            await asyncio.sleep(2)

    async def leave(self):
        if self.client:
            try:
                await asyncio.wait_for(self.client.disconnect(), 5)
            except Exception as e:
                note(f"{self.name}: {e or type(e).__name__}")


async def found(bleak, seconds):
    try:
        near = await bleak.BleakScanner.discover(seconds, return_adv=True)
    except (bleak.exc.BleakError, OSError) as e:
        problem(f"no scan: {e}")
    return sorted(near.values(), key=lambda pair: -pair[1].rssi)


async def bridge(bleak, args):
    near = await found(bleak, args.seconds)
    if args.list:
        for device, ad in near:
            print(f"{device.address}  {ad.rssi} dBm  {ad.local_name or device.name or '(no name)'}")
        return
    chosen = []
    for name in args.peripheral:
        right = [pair for pair in near if name.lower() == pair[0].address.lower()] or [pair for pair in near if name == (pair[1].local_name or pair[0].name)]
        if len(right) != 1:
            problem(f"{name}: " + (f"{len(right)} have that name; use an address" if right else "not found; --list shows what is near"))
        chosen += right
    instance = Instance()
    await instance.connect(args.port)
    peripherals = {p.address: p for p in (Peripheral(bleak, instance, *pair) for pair in chosen)}
    tasks = {asyncio.ensure_future(p.stay()) for p in peripherals.values()}
    for name in ("SIGTERM", "SIGHUP"):  # else the system would keep the real connections
        try:
            asyncio.get_running_loop().add_signal_handler(getattr(signal, name), asyncio.current_task().cancel)
        except (AttributeError, NotImplementedError):
            pass  # Windows
    try:
        while line := (await instance.lines.readline()).decode(errors="replace").split():
            if line[0] == "ask" and line[2] in peripherals:
                task = asyncio.ensure_future(peripherals[line[2]].answer(line[1], *line[3:]))
                tasks.add(task)
                task.add_done_callback(tasks.discard)
                continue
            if line[0] == "ble" and line[2] == "disconnected" and line[1] in peripherals:
                peripherals[line[1]].left()
            if line[0] == "error:" or line[0] == "ble" and line[1] in peripherals and args.verbose:
                note(" ".join(line))
        note("the instance ended, or restarted its app")
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await asyncio.gather(*(p.leave() for p in peripherals.values()))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("peripheral", nargs="*", help="its name or address")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--port", type=int)
    parser.add_argument("--seconds", type=float, default=5, help="how long to look for them (5)")
    parser.add_argument("--verbose", action="store_true", help="say what the app does")
    args = parser.parse_args()
    if args.port is None and len(args.peripheral) > 1 and args.peripheral[-1].isdigit():
        args.port = int(args.peripheral.pop())
    if not args.list and not args.peripheral:
        problem("name a peripheral; --list shows what is near")
    try:
        import bleak
        import bleak.exc
    except ImportError:
        problem("it needs Python's bleak: pip install bleak")
    if args.port is None and not args.list:
        import ctl
        running = ctl.instances()
        if len(running) != 1:
            problem("no instance with --control is running" if not running else "several are running; name a port: " + ", ".join(f"{p[1]} ({p[2]})" for p in running))
        args.port = running[0][1]
    try:
        asyncio.run(bridge(bleak, args))
    except (KeyboardInterrupt, asyncio.CancelledError):
        pass


if __name__ == "__main__":
    main()
