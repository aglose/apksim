#!/usr/bin/env python3
"""Offline checks for device-parity.py. Neither a device nor an APK is needed."""
import copy
import hashlib
import importlib.util
import io
import json
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("parity", Path(__file__).with_name("device-parity.py"))
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
PKG = p.PACKAGE
SERIAL = "test-serial"
BASE = f"/data/app/{PKG}-abc/base.apk"
STEPS = json.loads(p.TASK.read_bytes())["steps"]
KEYS = [x["target"]["text"] for x in STEPS]


class Fake:
    """A single authorized device. Reject unplanned commands, including any settings or data reset."""
    def __init__(self):
        self.mode = ""
        self.installed = False
        self.remapped = False
        self.listings = 0
        self.installs = self.uninstalls = self.step = 0

    def run(self, args, **kw):
        assert args[0] == "adb" and kw["timeout"] <= 180, args
        if args[1:] == ["devices", "-l"]:
            listing = f"{SERIAL} device usb:1-1 transport_id:91\n"
            if self.remapped:
                listing = f"other device usb:1-2 transport_id:91\n{SERIAL} device usb:1-1 transport_id:92\n"
            return subprocess.CompletedProcess(args, 0, listing.encode(), b"")
        assert args[1:3] == ["-s", SERIAL] and not self.remapped, args
        if args[-1] == p.DUMP:
            assert kw["timeout"] >= 60
        if args[3:] == ["exec-out", "screencap", "-p"]:
            png = Path(__file__).resolve().parents[1] / "testapks/flutter-fixture/assets/quad.png"
            return subprocess.CompletedProcess(args, 0, png.read_bytes(), b"")
        return subprocess.CompletedProcess(args, 0, self.command(args[3:]).encode(), b"")

    def command(self, args):
        if args[0] == "install":
            assert args[1:-1] == ["--streaming", "-R", "--user", "0", "--pkg", PKG] and not self.installed
            assert hashlib.sha256(Path(args[-1]).read_bytes()).hexdigest() == p.APK_SHA
            self.installs += 1
            if self.mode == "race":
                return "Failure\nSuccess"
            self.installed, self.step = True, 0
            return "Performing Streamed Install\nSuccess"
        if args == ["uninstall", PKG]:
            assert self.installed
            self.uninstalls += 1
            self.installed = False
            return "Success"
        assert args[:2] == ["shell", "-T"] and len(args) == 3, args
        cmd = args[2]
        if cmd.startswith("am start -W "):
            assert self.installed and cmd == ("am start -W --user 0 -a android.intent.action.MAIN -c "
                                              f"android.intent.category.LAUNCHER -n {PKG}/.activities.MainActivity")
            if self.mode == "no-start":  # am exits 0 here
                return "Starting: Intent { act=android.intent.action.MAIN }\nError: Activity not started, unable to resolve Intent"
            return "Status: ok"
        if cmd == "pm list packages -u --user all":
            self.listings += 1
            if self.mode == "before-install" and self.listings == 3:
                self.remapped = True  # after the second case's package query, just before install
            return "package:android\n" + (f"package:{PKG}" if self.mode == "present" else "")
        if cmd == "pm path --user 0 " + PKG:
            return "package:" + (BASE.replace("abc", "xyz") if self.mode == "replaced" and self.step else BASE)
        if cmd.startswith("sha256sum "):
            if self.mode == "before-uninstall" and self.step:
                self.remapped = True  # after verifying the path and digest, just before cleanup
            return ("bad" if self.mode == "modified" else p.APK_SHA) + "  " + BASE
        if cmd.startswith("input tap "):
            assert cmd == f"input tap {self.step*20+5} 5"
            self.step += 1
            return ""
        if cmd == p.DUMP:
            if self.mode == "timeout":
                raise subprocess.TimeoutExpired("adb", 15)
            displayed = ["", "7", "7×", "7×6", "42", "42+"][self.step]
            if self.mode == "wrong" and self.step == 4:
                displayed = "142"
            entries = [(k, "true") for k in KEYS] + [(displayed, "true"), ("42", "false")]
            if self.mode == "duplicate":
                entries.append(("7", "true"))
            nodes = "".join(f'<node package="{PKG}" text="{t}" visible-to-user="{v}" bounds="[{i*20},0][{i*20+10},10]"/>'
                            for i, (t, v) in enumerate(entries))
            return f'<hierarchy><node package="{PKG}" bounds="[0,0][200,200]">{nodes}</node></hierarchy>'
        return {"getprop ro.build.version.sdk": "36", "getprop ro.product.brand": "apksim" if self.mode == "self" else "test",
                "getprop apksim.package": PKG if self.mode == "disguised" else "",
                "getprop ro.kernel.qemu": "1" if self.mode == "emulator" else "", "getprop ro.boot.qemu": "",
                "getprop persist.sys.locale": "en-US", "am get-current-user": "0",
                "pm list users": "Users:\n UserInfo{0:Test:13} running" + ("\n UserInfo{10:Other:1}" if self.mode == "users" else ""),
                "dumpsys window": "mCurrentFocus=Window{123 u0 " + ("other" if self.mode == "overlay" else PKG) + "/.Main}"}[cmd]


class Check(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.apk = self.root / "app.apk"
        self.apk.write_bytes(b"fixture")
        self.fake = Fake()
        for mock in (patch("subprocess.run", self.fake.run), patch.object(p, "WAIT", 0),
                     patch.object(p, "APK_SHA", hashlib.sha256(b"fixture").hexdigest())):
            mock.start()
            self.addCleanup(mock.stop)

    def invoke(self, code, name, *args):
        dest = self.root / name
        stream = io.StringIO()
        with patch.object(sys, "argv", ["device-parity", *map(str, args), "--out", str(dest)]), \
                redirect_stdout(stream), redirect_stderr(stream):
            try:
                actual = p.main()
            except SystemExit as e:
                actual = e.code
        self.assertEqual(actual, code, stream.getvalue())
        self.assertNotIn(SERIAL, stream.getvalue())
        return dest

    def android(self, code, mode):
        self.fake.mode = mode
        return self.invoke(code, mode, "android", self.apk, "--serial", SERIAL, "--yes") / "evidence.json"

    def test_consent_pins_and_protection(self):
        self.invoke(2, "no-consent", "android", self.apk, "--serial", SERIAL)
        self.invoke(2, "no-serial", "android", self.apk, "--yes")
        with patch.object(p, "APK_SHA", "other"):
            self.android(2, "wrong-build")
        with patch.object(p, "TASK_SHA", "other"):
            self.android(2, "wrong-journey")
        for mode in ("present", "users", "self", "disguised"):
            self.assertFalse(self.android(2, mode).exists())
        self.assertEqual(self.fake.installs, 0)
        self.android(2, "race")
        self.assertEqual(self.fake.uninstalls, 0)

    def test_cleanup(self):
        for mode in ("overlay", "timeout"):
            self.assertFalse(self.android(2, mode).exists())
            self.assertFalse(self.fake.installed)
            self.assertEqual(self.fake.step, 0)
        self.assertEqual(self.fake.uninstalls, 2)
        self.android(2, "replaced")
        self.assertTrue(self.fake.installed)
        self.assertEqual(self.fake.uninstalls, 2)

    def test_activity_does_not_start(self):
        self.assertFalse(self.android(2, "no-start").exists())
        self.assertEqual((self.fake.installs, self.fake.uninstalls, self.fake.step), (1, 1, 0))

    def test_wrong_build(self):
        self.android(2, "modified")
        self.assertEqual(self.fake.uninstalls, 0)

    def test_transport_reassigned_after_first_case(self):
        self.assertFalse(self.android(2, "before-install").exists())
        self.assertTrue(self.fake.remapped)
        self.assertEqual((self.fake.installs, self.fake.uninstalls), (1, 1))

    def test_transport_reassigned_at_cleanup(self):
        self.assertFalse(self.android(2, "before-uninstall").exists())
        self.assertTrue(self.fake.remapped)
        self.assertEqual((self.fake.installs, self.fake.uninstalls), (1, 0))

    def test_labels(self):
        for mode, reason in (("duplicate", "target ambiguous"), ("wrong", "wrong result")):
            data = json.loads(self.android(1, mode).read_text())
            for statuses in data["runs"].values():
                self.assertEqual(statuses[-1], reason)

    def test_capture(self):
        folder = self.invoke(0, "saved", "android", self.apk, "--serial", SERIAL, "--yes", "--capture")
        self.assertEqual(sorted(x.name for x in folder.iterdir()), ["evidence.json", "negative-1.png", "negative-2.png"])

    def test_simulator_identity(self):
        sim = p.Simulator()
        reply = f"locales=en-US api=37 package={PKG} activity=Main behind=none name=Phone"
        sim.check_info(reply)
        self.assertEqual(sim.api, 37)
        for old, new in (("37", "36"), (PKG, "other"), ("en-US", "fr-FR"), ("none", "dialog"),
                         ("activity=Main", ""), ("Main", "none")):
            with self.assertRaises(p.ProbeError):
                sim.check_info(reply.replace(old, new))

    def test_comparison(self):
        device = self.android(0, "phone")
        evidence = json.loads(device.read_text())
        self.assertEqual(self.fake.installs, 4)
        self.assertEqual(self.fake.uninstalls, 4)
        self.assertEqual(list(device.parent.iterdir()), [device])
        self.assertNotIn(SERIAL, device.read_text())
        self.assertEqual(evidence["runs"]["negative-2"], ["ok"] * 3 + [p.NEGATIVE])
        self.assertEqual(evidence["runs"]["positive-1"], ["ok"] * 5)
        sim = self.root / "sim.json"
        sim.write_text(json.dumps(dict(evidence, target="apksim", api=37)))
        (device.parent / "negative-1.png").touch()
        (sim.parent / "negative-1.html").touch()
        folder = self.invoke(0, "match", "compare", sim, device)
        summary = (folder / "comparison.md").read_text()
        self.assertIn("apksim (API 37)", summary)
        self.assertIn("[Screen](../phone/negative-1.png)", summary)
        self.assertIn("[Layout](../negative-1.html)", summary)
        self.invoke(2, "match", "compare", sim, device)  # existing destination
        missing = self.invoke(2, "missing", "compare", sim)
        self.assertEqual(json.loads((missing / "comparison.json").read_text())["parity"], "unassessed")
        self.invoke(2, "same", "compare", sim, sim)
        emu = self.android(0, "emulator")
        self.invoke(2, "physical", "compare", sim, emu)
        self.invoke(0, "virtual", "compare", sim, emu, "--allow-emulator")
        bad = self.root / "bad.json"
        for i, key in enumerate(("apkSha256", "journeySha256", "runs", "api")):
            bad.write_text(json.dumps(dict(evidence, **{key: None})))
            self.invoke(2, f"bad-{i}", "compare", sim, bad)
        edited = copy.deepcopy(evidence)
        edited["runs"]["negative-1"] = ["ok"] * 5
        bad.write_text(json.dumps(edited))
        self.invoke(2, "bad-control", "compare", sim, bad)
        evidence["runs"]["positive-2"] = ["ok"] * 3 + ["wrong result"]
        bad.write_text(json.dumps(evidence))
        diff = self.invoke(1, "diff", "compare", sim, bad)
        self.assertEqual(json.loads((diff / "comparison.json").read_text())["failures"],
                         [dict(case="positive-2", target="usb", step=4, reason="wrong result")])


if __name__ == "__main__":
    unittest.main()
