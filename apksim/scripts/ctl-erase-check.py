#!/usr/bin/env python3
"""Check ctl.py erase with temporary slots only. No APK or running instance needed."""
import contextlib, fcntl, io, shutil, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import patch

import ctl

PKG = "org.Example_2.App3"


class Erase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.data = self.root / "work/cache/data"
        (self.data / PKG / "default").mkdir(parents=True)
        (self.data / "org.other" / "default").mkdir(parents=True)

    def refused(self, *args):
        # A final refusal from rmtree is too late: a lock probe can already have created a file.
        with patch.object(ctl, "DATA", str(self.data)), patch.object(ctl, "in_use", return_value=False) as probe, \
                patch.object(ctl.shutil, "rmtree") as remove, contextlib.redirect_stderr(io.StringIO()), \
                contextlib.redirect_stdout(io.StringIO()):
            status = ctl.main(["erase", *args])
        probe.assert_not_called()
        remove.assert_not_called()
        self.assertNotEqual(status, 0)

    def test_selection(self):
        outside = self.root / "outside"
        (outside / "default").mkdir(parents=True)
        (self.data / "org.link").symlink_to(outside)
        (self.data / "org.bad-name" / "default").mkdir(parents=True)
        for name in ("", ".", "..", str(outside), "../../../outside", str(self.data / PKG), "./" + PKG,
                     PKG + "/", PKG + "/default", PKG + "/../org.other", PKG.lower(), "org.missing",
                     "org.link", "org.bad-name"):
            with self.subTest(name=name):
                self.refused(name)
        self.refused()
        self.refused(PKG, "org.other")

    def test_links_before_any_probe(self):
        slot = self.data / PKG / "instance-1"
        slot.symlink_to(self.root)
        self.refused(PKG)
        slot.unlink()
        slot.mkdir()
        (slot / ".lock").symlink_to(self.root / "absent")
        self.refused(PKG)

    def test_linked_data_root(self):
        for folder in (self.data, self.data.parent):
            target = folder.with_suffix(".real")
            folder.rename(target)
            folder.symlink_to(target)
            self.refused(PKG)
            folder.unlink()
            target.rename(folder)

    def test_busy_then_idle(self):
        # Run a copy so even the checkout default and the installed release marker are private.
        script = self.root / "scripts/ctl.py"
        script.parent.mkdir()
        shutil.copyfile(ctl.__file__, script)
        env = dict(HOME=str(self.root), XDG_STATE_HOME=str(self.root / "state"))
        installed = self.root / ("Library/Application Support/apksim" if sys.platform == "darwin" else "state/apksim")
        for state in (self.root / "work", installed, self.root / "custom state"):
            if state == installed:
                (self.root / "work/release").touch()
            elif state != self.root / "work":
                env["APKSIM_HOME"] = str(state)
            data = state / "cache/data"
            package = data / PKG
            for slot in ("default", "default.device", "instance-1", "instance-1.device"):
                (package / slot).mkdir(parents=True, exist_ok=True)
            other = data / "org.other/default"
            other.mkdir(parents=True, exist_ok=True)
            cmd = [sys.executable, script, "erase", PKG]
            with (package / "instance-1/.lock").open("w") as lock:
                fcntl.lockf(lock, fcntl.LOCK_EX)
                busy = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(busy.returncode, 1, busy)
                self.assertIn("in use", busy.stderr)
                self.assertTrue((package / "default.device").is_dir())
            subprocess.run(cmd, env=env, check=True, capture_output=True, timeout=10)
            self.assertFalse(package.exists())
            self.assertTrue(other.is_dir())


if __name__ == "__main__":
    unittest.main()
