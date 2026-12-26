#!/usr/bin/env python3
"""Synthetic data slots and seed walks. No APK, launcher or simulator needed."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import crawl


def age(path):
    for item in [*path.rglob("*"), path]:
        os.utime(item, (1, 1))


class Cleanup(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.data = self.root / "cache/data/test"
        self.data.mkdir(parents=True)

    def prepared(self, name):
        for suffix in ("", ".device"):
            folder = self.data / (name + "-0" + suffix)
            folder.mkdir()
            (folder / "value").write_text("prepared")
            (folder / ".lock").touch()
            age(folder)

    def kept(self, name):
        with patch.object(crawl, "apk_package", return_value="test"), \
                patch.object(crawl.snapshot, "state_dir", return_value=str(self.root)):
            return crawl.KeptSlot("unused", ["--data-slots", name])

    def test_matching_names(self):
        names = ["k1234abcd0", "k1234abcd1g2"]
        for name in names:
            self.prepared(name)
        kept = self.kept(names[0])
        for name in names:
            for suffix in ("", ".device"):
                self.assertEqual((self.data / (name + "-0" + suffix) / "value").read_text(), "prepared")
        kept.restore(3, 7)
        clone = Path(kept.slot(3, 7))
        self.assertEqual((clone / "value").read_text(), "prepared")
        self.assertEqual((Path(str(clone) + ".device") / "value").read_text(), "prepared")
        kept.remove_one(3, 7)
        self.assertFalse(clone.exists())
        self.assertFalse(Path(str(clone) + ".device").exists())

    def test_collision_and_partial_copy(self):
        self.prepared("source")
        kept = self.kept("source")
        for gen, suffix in enumerate(("", ".device")):
            other = Path(kept.slot(0, gen) + suffix)
            other.mkdir()
            (other / "value").write_text("other")
            with self.assertRaises(FileExistsError):
                kept.restore(0, gen)
            kept.remove_one(0, gen)
            kept.remove()
            self.assertEqual((other / "value").read_text(), "other")
            self.assertFalse(Path(kept.slot(0, gen) + ("" if suffix else ".device")).exists())
        copy = crawl.copy_tree

        def partial(src, dst):
            copy(src, dst)
            if dst.endswith(".device"):
                raise OSError("copy failed")

        with patch.object(crawl, "copy_tree", side_effect=partial), self.assertRaisesRegex(OSError, "copy failed"):
            kept.restore(1)
        kept.remove()
        self.assertFalse(Path(kept.slot(1)).exists())
        self.assertFalse(Path(kept.slot(1) + ".device").exists())
        self.assertEqual((self.data / "source-0/value").read_text(), "prepared")
        self.assertEqual((self.data / "source-0.device/value").read_text(), "prepared")

    def test_reused_name(self):
        self.prepared("source")
        kept = self.kept("source")
        kept.restore(1)
        for suffix in ("", ".device"):
            Path(kept.slot(1) + suffix).rename(self.root / ("old" + suffix))
        other = self.kept("source")
        other.token = kept.token
        other.restore(1)
        kept.remove()
        self.assertTrue(Path(other.slot(1)).exists())
        other.remove()
        self.assertFalse(Path(other.slot(1)).exists())

    def test_stale_copies(self):
        self.prepared("source")
        kept = self.kept("source")
        for i in range(4):
            kept.restore(i, 1)
            age(Path(kept.slot(i, 1)))
            age(Path(kept.slot(i, 1) + ".device"))
        kept.restore(4, 1)  # too recent
        # A marked copy selected as the next source, a locked copy, a replaced companion and an abandoned pair.
        replaced = Path(kept.slot(2, 1) + ".device")
        replaced.rename(self.root / "old")
        replaced.mkdir()
        (replaced / "other").touch()
        age(replaced)
        lock = os.path.join(kept.slot(1, 1), ".lock")
        code = """import fcntl, sys
with open(sys.argv[1], 'r+') as f:
    fcntl.lockf(f, fcntl.LOCK_EX)
    print('locked', flush=True)
    sys.stdin.read()
"""
        with subprocess.Popen([sys.executable, "-c", code, lock], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as p:
            self.assertEqual(p.stdout.readline(), b"locked\n")
            self.kept(kept.slot_name(0, 1))
        for i in range(5):
            for suffix in ("", ".device"):
                self.assertEqual(Path(kept.slot(i, 1) + suffix).exists(), i != 3, (i, suffix))
        kept.remove_one(2, 1)
        self.assertTrue((replaced / "other").exists())

    def walk(self, seed, out, fail=False):
        apk = self.root / "unused.apk"
        apk.touch()
        argv = ["crawl", str(apk), "--out", str(out), "--seed", str(seed), "--only", "A", "--no-captures"]
        with patch.object(sys, "argv", argv), patch.object(crawl, "Explorer") as explorer, \
                patch.object(crawl.signal, "signal"), patch.object(crawl, "write_report", return_value=False):
            walk = explorer.return_value
            walk.t_explore = 0
            walk.variant_aliases = {}
            walk.doc.return_value = {"seconds": {}, "findings": [], "screens": []}
            if fail:
                walk.pool.side_effect = RuntimeError("launch failed")
                with self.assertRaisesRegex(RuntimeError, "launch failed"):
                    crawl.main()
                return
            walk.carry_captures.side_effect = lambda src: self.assertEqual(Path(src("screens/A/image")).read_text(), "old")
            with self.assertRaises(SystemExit) as exit:
                crawl.main()
            self.assertEqual(exit.exception.code, 0)
            walk.carry_captures.assert_called_once()

    def seed(self, name):
        seed = self.root / name
        (seed / "screens/A").mkdir(parents=True)
        (seed / "screens/A/image").write_text("old")
        (seed / "crawl.json").write_text(json.dumps({"screens": [{"id": "A"}]}))
        return seed

    def test_external_seed(self):
        seed = self.seed(".seed")
        (seed / "other").touch()
        self.walk(seed, self.root / "out")
        for item in ("crawl.json", "screens/A/image", "other"):
            self.assertTrue((seed / item).exists(), item)

    def test_nested_seed(self):
        seed = self.seed("out/screens/.seed")
        with self.assertRaises(SystemExit) as exit:
            self.walk(seed, self.root / "out", fail=True)
        self.assertEqual(exit.exception.code, 2)
        self.assertTrue((seed / "screens/A/image").exists())

    def test_interrupted_in_place(self):
        seed = self.seed("run")
        self.walk(seed, seed, fail=True)
        self.assertTrue((seed / ".seed/screens/A/image").exists())
        (seed / "screens/B").mkdir(parents=True)
        self.walk(seed, seed)
        self.assertFalse((seed / ".seed").exists())

    def test_publish_failure(self):
        seed = self.seed("run")
        with patch.object(crawl, "write_finished", side_effect=OSError("write failed")), self.assertRaises(OSError):
            self.walk(seed, seed)
        stranded = seed / ".seed/screens/A/image"
        self.assertEqual(stranded.read_text(), "old")
        self.walk(seed, self.root / "separate")  # use the interrupted seed without moving anything
        self.assertEqual(stranded.read_text(), "old")
        sibling = seed / ".seed/other"
        sibling.touch()
        self.walk(seed, seed)
        self.assertTrue(sibling.exists())
        self.assertFalse(stranded.exists())

    def test_unrelated_stage(self):
        seed = self.seed("run")
        other = seed / ".seed/screens/unrelated"
        other.mkdir(parents=True)
        (other / "value").touch()
        (seed / ".seed/other").touch()
        self.walk(seed, self.root / "out")
        self.assertTrue((other / "value").exists())
        self.assertTrue((seed / ".seed/other").exists())
        with self.assertRaises(SystemExit) as exit:
            self.walk(seed, seed, fail=True)
        self.assertEqual(exit.exception.code, 2)
        self.assertTrue((other / "value").exists())
        self.assertTrue((seed / "screens/A/image").exists())


if __name__ == "__main__":
    unittest.main()
