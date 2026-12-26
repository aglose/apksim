#!/usr/bin/env python3
"""Exercise credentials-check.py's device path with simulated adb replies only."""
from io import StringIO
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

PACKAGE = "dev.apksim.credentials"
LIST = "shell pm list packages -u --user all"
INSTALL = f"install -R --pkg {PACKAGE} fixture.apk"
PATH = f"shell pm path {PACKAGE}"
REMOVE = f"uninstall {PACKAGE}"
STAMP = "1750000000.123456789"
ABSENT = f"package:android\npackage:{PACKAGE}.other\n"
BASE = f"package:/data/app/~~random/{PACKAGE}-abc/base.apk"
SETUP = [(LIST, ABSENT), (INSTALL, "Performing Streamed Install\nSuccess\n"), (PATH, BASE)]
START = [("shell date +%s.%N", STAMP), (f"shell am start -W -n {PACKAGE}/.MainActivity", "Status: ok\n")]
LOG = f"logcat -d -T {STAMP} -s credfixture"
ANSWERS = "I credfixture: manager: true\nI credfixture: done\n"
CLEANUP = [(PATH, BASE), (REMOVE, "Success\n")]


class Device(unittest.TestCase):
    def drive(self, steps, expected=None):
        pending = list(steps)

        def adb(cmd, **kwargs):
            self.assertTrue(pending, cmd)
            command, stdout, *status = pending.pop(0)
            self.assertEqual(cmd, ["adb", "-s", "fake", *command.split()])
            if isinstance(stdout, Exception):
                raise stdout
            return subprocess.CompletedProcess(cmd, status[0] if status else 0, stdout, "")

        failure = None
        with patch("subprocess.Popen", side_effect=AssertionError("no subprocesses")), patch("subprocess.run", adb):
            check = runpy.run_path(str(Path(__file__).with_name("credentials-check.py")))
            if expected is None:
                with self.assertRaises(SystemExit) as error:
                    check["on_device"]("fake", "fixture.apk")
                self.assertTrue(error.exception.code)
                failure = str(error.exception)
            else:
                self.assertEqual(check["on_device"]("fake", "fixture.apk"), expected)
        self.assertFalse(pending)
        return failure

    def test_refuse_existing_or_uncertain(self):
        for listing in ("", ABSENT + "Error\n", ABSENT + f"package:{PACKAGE}\n"):
            with self.subTest(listing=listing):
                self.drive([(LIST, listing)])
        self.drive([(LIST, ABSENT, 1)])

    def test_failed_or_unconfirmed_install_stops_immediately(self):
        for reply in (("Success", 1), ("Failure\nSuccess",), ("Error\nSuccess",), ("",),
                      (subprocess.TimeoutExpired("adb", 120),)):
            with self.subTest(reply=reply):
                self.drive([(LIST, ABSENT), (INSTALL, *reply)])

    def test_cleanup_requires_same_install(self):
        self.drive(SETUP[:2] + [(PATH, "")])
        self.drive(SETUP + START + [(LOG, ANSWERS), (PATH, BASE.replace("abc", "xyz"))])
        with patch("sys.stderr", new_callable=StringIO) as warn:
            failure = self.drive(SETUP + START + [(LOG, "", 1), (PATH, BASE, 1)])
        self.assertIn("logcat", failure)
        self.assertIn("may still be installed", warn.getvalue())

    def test_cleanup_on_failure(self):
        self.drive(SETUP + START + [(LOG, subprocess.TimeoutExpired("adb", 120))] + CLEANUP)
        self.drive(SETUP + [("shell date +%s.%N", "unknown")] + CLEANUP)

    def test_unconfirmed_cleanup_fails_run(self):
        self.drive(SETUP + START + [(LOG, ANSWERS), (PATH, BASE), (REMOVE, "Failure")])
        error = self.drive(SETUP + START + [(LOG, ANSWERS), (PATH, BASE), (REMOVE, "Failure [busy]", 1)])
        self.assertIn("Failure [busy]", error)

    def test_fresh_run(self):
        self.drive(SETUP + START + [(LOG, ANSWERS)] + CLEANUP, {"manager": "true"})


if __name__ == "__main__":
    unittest.main()
