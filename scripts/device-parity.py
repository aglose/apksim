#!/usr/bin/env python3
"""Check the pinned OpenCalc journey on apksim and a dedicated Android device. See docs/device-parity.md."""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import signal
import subprocess
import sys
import tempfile
import time
from urllib.parse import quote
import xml.etree.ElementTree as ET

import journey
import layout
import snapshot

PACKAGE = "com.darkempire78.opencalculator"
ACTIVITY = PACKAGE + "/.activities.MainActivity"
APK_SHA = "2642613868a8a80f0ce963a4863bc153e7281b97b3bbdf36ca92a99dded7134a"
TASK_SHA = "645a45cbcabc0bf3bff13118e41c2f578711ffe5e3242aed054afdd3525f2a1b"
TASK = Path(__file__).resolve().parent / "journeys/opencalculator/multiply.json"
IDENTITY = dict(schema=1, apkSha256=APK_SHA, journeySha256=TASK_SHA)
CASES = ("positive-1", "negative-1", "positive-2", "negative-2")
WAIT = 5
NEGATIVE = "expected 43, saw 42"
FAILURES = ("target missing", "target ambiguous", "wrong result")


class ProbeError(ValueError):
    pass


def require(ok, message):
    if not ok:
        raise ProbeError(message)


def run_steps(device, steps, negative):
    """One selector and assertion policy on both platforms. Never save arbitrary screen text."""
    results = []
    for step in steps:
        label = step["target"]["text"]
        until = time.monotonic() + WAIT
        while True:
            hits = [bounds for text, bounds in device.nodes() if text == label]
            if hits or time.monotonic() >= until:
                break
            time.sleep(.2)
        if len(hits) != 1:
            return results + ["target ambiguous" if hits else "target missing"]
        left, top, right, bottom = hits[0]
        device.tap((left + right) // 2, (top + bottom) // 2)
        if step.get("expect"):
            control = negative and step["n"] == 4
            wanted = "43" if control else step["expect"][0]
            until = time.monotonic() + WAIT
            while True:
                shown = {text for text, _ in device.nodes()}
                if wanted in shown:
                    break
                if time.monotonic() >= until:
                    # A missing equals key, a crash or an empty tree must never count as the negative control.
                    return results + [NEGATIVE if control and "42" in shown else "wrong result"]
                time.sleep(.2)
            if control:
                return results + ["wrong result"]
        results.append("ok")
    return results


class Simulator:
    kind = "apksim"
    api = None

    def check_info(self, reply):
        info = dict(token.split("=", 1) for token in reply.partition(" name=")[0].split() if "=" in token)
        require(info.get("package") == PACKAGE and info.get("behind") == "none"
                and info.get("activity") not in (None, "", "none"),
                "OpenCalc must be in the foreground")
        require(info.get("locales", "").split(",")[0] == "en-US", "expected an en-US simulator")
        require(re.fullmatch(r"[1-9][0-9]", info.get("api", "")), "invalid simulator API level")
        api = int(info["api"])
        require(self.api is None or self.api == api, "simulator API level changed between launches")
        self.api = api

    @contextlib.contextmanager
    def launch(self, apk, home):
        (home / "logs").mkdir()
        env = dict(APKSIM_HOME=str(home), APKSIM_NO_PIN="1", APKSIM_NO_TRAIN="1", APKSIM_APK_AOT="0",
                   APKSIM_DEVICE_PROFILE="", NO_SANDBOX="")
        self.app = snapshot.Worker(0, [{"device": "phone"}], dict(
            out=home, spec={}, snapshot=False, launch_env=env, apk=str(apk),
            apksim=["--no-network", "--no-defaults", "--no-autofill", "--no-relaunch-on-exit", "--locale", "en-US"]))
        try:
            self.app.start()
            self.app.sock.settimeout(15)
            self.settle()
            self.check_info(self.app.expect("info"))
            yield
        finally:
            self.app.quit(fast=True)
        require(self.app.proc.returncode == 0, "apksim exited abnormally")

    def settle(self):
        require(self.app.send("settle 5000 200").startswith(("settled", "error: not settled")),
                "unexpected settle reply")

    def nodes(self):
        rows = journey.nodes(self.app.expect)
        return [(n["text"], n["bounds"]) for n in rows if "text" in n and "offscreen" not in n["flags"]
                and n["bounds"][0] < n["bounds"][2] and n["bounds"][1] < n["bounds"][3]]

    def tap(self, x, y):
        self.app.expect(f"tap {x} {y}")
        self.settle()

    def capture(self, base):
        tree, png, changed = layout.capture(self.app.send)
        base.with_suffix(".png").write_bytes(png)
        base.with_suffix(".html").write_text(layout.render(tree, png, changed=changed), encoding="utf-8")


def adb(*args, timeout=60):
    # Mention the operation only. The command line or stderr can identify a device or expose app text.
    operation = args[2] if args[0] == "-s" else args[0]
    if operation == "shell":
        operation = "uiautomator" if args[-1] == DUMP else args[-1].split()[0]
    try:
        result = subprocess.run(["adb", *args], capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        raise ProbeError(f"adb {operation} timed out") from None
    except OSError:
        raise ProbeError("adb unavailable, check your platform-tools installation") from None
    warnings = result.stderr.strip().splitlines()
    if args == ("devices", "-l"):
        warnings = [s for s in warnings if not s.startswith((b"* daemon not running", b"* daemon started successfully"))]
    require(result.returncode == 0 and not warnings, f"adb {operation} failed, check the dedicated device")
    return result.stdout


# No shared /sdcard file and no shell interpolation of anything from a UI dump.
DUMP = """d=$(mktemp -d /data/local/tmp/apksim-parity.XXXXXXXX) || exit 1
test -n "$d" || exit 1
trap 'rm -f "$d/ui.xml"; rmdir "$d"' EXIT
uiautomator dump "$d/ui.xml" >/dev/null && cat "$d/ui.xml"
"""


class Android:
    def connection(self):
        listing = [line.split() for line in adb("devices", "-l").decode().splitlines()]
        rows = [row for row in listing if row and row[0] == self.serial]
        require(len(rows) == 1 and rows[0][1:2] == ["device"], "choose one connected, authorized adb serial")
        ids = [s for s in rows[0] if re.fullmatch(r"transport_id:[0-9]+", s)]
        require(len(ids) == 1 and sum(ids[0] in row for row in listing) == 1, "adb transport ID unavailable or ambiguous")
        return ids[0], tuple(token for token in rows[0] if token.startswith("usb:"))

    def __init__(self, serial):
        self.serial = serial
        self.original = self.connection()
        brand = self.shell("getprop ro.product.brand")
        # The brand can be overridden (--build, a device profile), so ask for apksim's own property too.
        require(brand and "apksim" not in brand.lower() and not self.shell("getprop apksim.package"), "an apksim instance cannot be the reference")
        qemu = {self.shell("getprop ro.kernel.qemu"), self.shell("getprop ro.boot.qemu")}
        if "1" in qemu or serial.startswith("emulator-"):
            self.kind = "emulator"
        else:
            require(qemu <= {"", "0"} and self.original[1],
                    "a physical reference needs an identifiable USB transport")
            self.kind = "usb"
        api = self.shell("getprop ro.build.version.sdk")
        require(re.fullmatch(r"[1-9][0-9]", api), "invalid Android API level")
        self.api = int(api)
        locale = self.shell("getprop persist.sys.locale") or self.shell("getprop ro.product.locale")
        require(locale == "en-US", "use an en-US test device")

    def command(self, *args, timeout=60):
        # A restarted adb server can reassign a transport ID. Check the pairing on every call,
        # including cleanup, and address the serial even if the server restarts after the check.
        require(self.connection() == self.original, "adb connection changed, refusing to continue")
        return adb("-s", self.serial, *args, timeout=timeout)

    def shell(self, command, timeout=60):
        return self.command("shell", "-T", command, timeout=timeout).decode().strip()

    def single_user(self):
        users = self.shell("pm list users")
        require(self.shell("am get-current-user") == "0" and re.findall(r"UserInfo\{(\d+):", users) == ["0"],
                "use a dedicated single-user device")

    def absent(self):
        self.single_user()
        packages = self.shell("pm list packages -u --user all").splitlines()
        require("package:android" in packages and all(re.fullmatch(r"package:[\w.]+", s) for s in packages),
                "cannot verify installed and retained packages")
        require("package:" + PACKAGE not in packages, "OpenCalc or retained data found, use a clean device")

    def identity(self):
        path = self.shell("pm path --user 0 " + PACKAGE)
        require(re.fullmatch(r"package:/data/app/\S+/base\.apk", path), "cannot identify the installation")
        digest = self.shell("sha256sum " + shlex.quote(path[8:]))
        require(digest.split()[:1] == [APK_SHA], "unexpected APK on device")
        return path

    @contextlib.contextmanager
    def launch(self, apk, home):
        self.absent()
        # adb installs replace by default. -R also refuses an install racing the check above.
        try:
            response = self.command("install", "--streaming", "-R", "--user", "0", "--pkg", PACKAGE,
                                    str(apk), timeout=180)
            require(response.strip().splitlines() in ([b"Success"], [b"Performing Streamed Install", b"Success"]),
                    "install not confirmed")
            original = self.identity()
        except (OSError, ValueError):
            raise ProbeError("install or identity check failed, inspect the device before retrying") from None
        try:
            # By name: am resolves an implicit intent only against filters with CATEGORY_DEFAULT, which this one lacks.
            status = self.shell("am start -W --user 0 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n "
                                + ACTIVITY)
            require("Status: ok" in status.splitlines(), "activity did not start")
            yield
        finally:
            try:
                self.single_user()
                require(self.identity() == original, "installation changed")
                require(self.command("uninstall", PACKAGE).strip() == b"Success", "uninstall failed")
                self.absent()
            except (ValueError, OSError):
                raise ProbeError("cleanup could not be confirmed, inspect the OpenCalc installation") from None

    def focused(self):
        focus = re.findall(r"mCurrentFocus=Window\{\S+ u0 ([^/\s]+)/", self.shell("dumpsys window"))
        require(focus == [PACKAGE], "OpenCalc must be the only focused window")

    def nodes(self):
        raw = self.shell(DUMP, timeout=90)
        self.focused()
        require(0 < len(raw) < 2_000_000 and "<!" not in raw, "invalid UI dump")
        tree = ET.fromstring(raw)
        require(tree.tag == "hierarchy" and len(tree) == 1 and tree[0].get("package") == PACKAGE,
                "unexpected active window")
        rows = []
        for node in tree.iter("node"):
            if node.get("package") != PACKAGE or node.get("visible-to-user", "true") != "true":
                continue
            rect = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
            if rect:
                x, y, r, b = map(int, rect.groups())
                if x < r and y < b:
                    rows.append((node.get("text"), (x, y, r, b)))
        require(rows, "no visible OpenCalc bounds")
        return rows

    def tap(self, x, y):
        self.focused()
        self.shell(f"input tap {x} {y}")

    def capture(self, base):
        self.focused()
        png = self.command("exec-out", "screencap", "-p")
        self.focused()
        layout.png_size(png)
        base.with_suffix(".png").write_bytes(png)


def passed(name, results):
    return results == (["ok"] * 3 + [NEGATIVE] if name.startswith("negative") else ["ok"] * 5)


def save(path, data):
    with path.open("x", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def collect(args):
    task = TASK.read_bytes()
    require(hashlib.sha256(task).hexdigest() == TASK_SHA, "unexpected OpenCalc journey")
    steps = json.loads(task)["steps"]
    with tempfile.TemporaryDirectory(prefix="apksim-parity-") as tmp:
        root = Path(tmp).resolve()
        apk = root / "app.apk"
        require(args.apk.is_file(), "expected a local APK")
        apk.write_bytes(args.apk.read_bytes())
        require(hashlib.sha256(apk.read_bytes()).hexdigest() == APK_SHA, "expected the pinned OpenCalc APK")
        device = Android(args.serial) if args.command == "android" else Simulator()
        evidence = dict(IDENTITY, target=device.kind, api=device.api, runs={}, host=platform.system(),
                        architecture=platform.machine(), parity="unassessed")
        for case in CASES:
            home = root / case
            home.mkdir()
            with device.launch(apk, home):
                evidence["api"] = device.api
                results = run_steps(device, steps, case.startswith("negative"))
                if args.capture and (not passed(case, results) or case.startswith("negative")):
                    device.capture(args.out / case)
            evidence["runs"][case] = results
            print(case, len(results), results[-1], flush=True)
    save(args.out / "evidence.json", evidence)
    print("Parity unassessed until both sides are compared")
    return int(not all(passed(k, v) for k, v in evidence["runs"].items()))


def read(path, kinds):
    def unique(items):
        require(len(dict(items)) == len(items), "duplicate evidence key")
        return dict(items)

    evidence = json.loads(path.read_bytes(), object_pairs_hook=unique)
    require(type(evidence["schema"]) is int, "invalid evidence schema")
    require(all(evidence.get(k) == v for k, v in IDENTITY.items()) and evidence.get("target") in kinds,
            "wrong source, APK, journey or schema")
    api = evidence["api"]
    require(type(api) is int and 10 <= api <= 99, "unexpected API level")
    runs = evidence["runs"]
    require(set(runs) == set(CASES), "need two positive and two negative runs")
    for case, statuses in runs.items():
        require(isinstance(statuses, list) and 1 <= len(statuses) <= 5 and statuses[:-1] == ["ok"] * (len(statuses) - 1)
                and (passed(case, statuses) or statuses[-1] in FAILURES), "invalid step evidence")
    return evidence


def summary(args, report, sim, android):
    # Generate links only for known case names and files next to their own evidence.
    def cell(side, path, case):
        if not side:
            return "Unassessed"
        results = side["runs"][case]
        result = "Passed" if passed(case, results) else f"Step {len(results)} failed ({results[-1]})"
        for ext, label in (("png", "Screen"), ("html", "Layout")):
            image = path.parent / f"{case}.{ext}"
            if image.is_file() and not image.is_symlink():
                result += f" · [{label}]({quote(os.path.relpath(image, args.out))})"
        return result

    reference = f'{android["target"]}, API {android["api"]}' if android else "no reference"
    lines = [f'# OpenCalc multiplication · {report["parity"]}', "",
             "Negative controls pass when step four expects 43 and the app shows 42.", "",
             f"| Run | apksim (API {sim['api']}) | Android ({reference}) |", "|---|---|---|"]
    for name in CASES:
        lines.append(f"| {name} | {cell(sim, args.sim, name)} | {cell(android, args.android, name)} |")
    with (args.out / "comparison.md").open("x", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def compare(args):
    sim = read(args.sim, ("apksim",))
    android = read(args.android, ("usb", "emulator")) if args.android else None
    report = dict(IDENTITY, parity="unassessed", apksimApi=sim["api"], reference=android["target"] if android else None,
                  api=android["api"] if android else None, failures=[])
    for side in (sim, android):
        if side:
            for case, statuses in side["runs"].items():
                if not passed(case, statuses):
                    report["failures"].append(dict(target=side["target"], case=case, step=len(statuses), reason=statuses[-1]))
    if android and (android["target"] == "usb" or args.allow_emulator):
        report["parity"] = "failed" if report["failures"] else "passed"
    summary(args, report, sim, android)
    save(args.out / "comparison.json", report)
    print("OpenCalc", report["reference"] or "no Android reference", report["parity"])
    return {"passed": 0, "failed": 1, "unassessed": 2}[report["parity"]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for command in ("apksim", "android", "compare"):
        p = sub.add_parser(command, allow_abbrev=False)
        p.add_argument("--out", type=Path, required=True, help="new private output directory")
        if command == "compare":
            p.add_argument("sim", type=Path)
            p.add_argument("android", type=Path, nargs="?")
            p.add_argument("--allow-emulator", action="store_true", help="accept an emulator as the Android reference")
        else:
            p.add_argument("apk", type=Path, help="pinned OpenCalc build 53")
            p.add_argument("--capture", action="store_true", help="save failure and negative control screens locally")
            if command == "android":
                p.add_argument("--serial", required=True)
                p.add_argument("--yes", action="store_true", required=True, help="install, drive and uninstall on a dedicated test device")
    args = parser.parse_args()
    try:
        try:
            args.out.mkdir(mode=0o700, parents=True)
        except FileExistsError:
            raise ProbeError("--out already exists, choose a new folder") from None
        return compare(args) if args.command == "compare" else collect(args)
    except (ValueError, OSError, ET.ParseError, snapshot.Closed, snapshot.StepFailed, KeyError, TypeError, AttributeError, IndexError, RecursionError) as e:
        print("device-parity:", str(e) if isinstance(e, ProbeError) else f"setup, control or evidence error ({type(e).__name__})", file=sys.stderr)
        return 2


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    sys.exit(main())
