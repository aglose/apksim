#!/usr/bin/env python3
"""Exercise bisect-rec-check.py up to the first bisect, without a simulator or Docker."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


class OutputCheck(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.root = Path(stack.enter_context(tempfile.TemporaryDirectory())).resolve()
        stack.enter_context(patch.dict(os.environ, HOME=str(self.root), TMPDIR=str(self.root),
                                      APKSIM_HOME=str(self.root / "state")))
        self.log = stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        script = Path(__file__).with_name("bisect-rec-check.py")
        spec = importlib.util.spec_from_file_location("driver", script)
        self.driver = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.driver)
        self.driver.ROOT = str(self.root)
        self.process = stack.enter_context(patch.object(self.driver, "subprocess"))
        self.record = stack.enter_context(patch.object(self.driver, "record"))
        self.bisect = stack.enter_context(patch.object(self.driver, "bisect", side_effect=StopIteration))
        self.app = self.root / "input.apk"
        self.app.write_bytes(b"app")
        self.out = self.root / "out"

    def invoke(self, *args):
        with patch.object(sys, "argv", ["bisect-rec-check.py", str(self.app), *map(str, args)]):
            self.driver.main()

    def refuse(self, *args):
        with self.assertRaises(SystemExit) as error:
            self.invoke(*args)
        self.assertTrue(error.exception.code)
        self.assertFalse(self.process.mock_calls)
        self.record.assert_not_called()
        self.bisect.assert_not_called()
        return str(error.exception.code)

    def test_nonempty(self):
        self.out.mkdir()
        sentinel = self.out / "app.apk"
        sentinel.write_bytes(b"keep")
        self.refuse(self.out)
        self.assertEqual(sentinel.read_bytes(), b"keep")

    def test_missing_app(self):
        self.app.unlink()
        self.refuse(self.out)
        self.assertFalse(self.out.exists())
        self.out.mkdir()
        sentinel = self.out / "unrelated"
        sentinel.write_bytes(b"keep")
        self.refuse(self.out)
        self.assertEqual(sentinel.read_bytes(), b"keep")

    def test_links(self):
        target = self.root / "target"
        target.mkdir()
        self.out.symlink_to(target)
        self.refuse(self.out)
        self.refuse(self.out / "new")
        self.refuse("--out-parent", self.out)
        (self.root / "work").symlink_to(target)
        self.refuse()
        self.assertEqual(list(target.iterdir()), [])
        self.out.unlink()
        self.out.mkdir()
        link = self.out / "app.apk"
        link.symlink_to(self.app)
        self.refuse(self.out)
        self.assertTrue(link.is_symlink())
        self.assertEqual(self.app.read_bytes(), b"app")

    def test_traversal(self):
        target = self.root / "target"
        target.mkdir()
        link = self.root / "link"
        link.symlink_to(target)
        # The missing component hides the link from lstat until resolve() removes "missing/..".
        hidden = self.root / "missing/../link"
        self.refuse(hidden)
        self.refuse("--out-parent", hidden)
        self.refuse(self.root / "missing/../new")
        self.refuse(link / "../new")
        self.assertEqual(list(target.iterdir()), [])
        self.assertFalse((self.root / "new").exists())

    def test_inputs(self):
        for option in ("--bundle", "--changed"):
            self.refuse(self.out, option, self.root / "missing")
            self.assertFalse(self.out.exists())
        self.out.mkdir()
        inside = self.out / "input"
        inside.touch()
        alias = self.root / "alias"
        alias.symlink_to(inside)
        for option in ("--bundle", "--changed"):
            self.assertIn("inside OUT", self.refuse(self.out, option, alias))
        self.app = alias
        self.assertIn("inside OUT", self.refuse(self.out))
        self.assertEqual(list(self.out.iterdir()), [inside])

    def stage(self, *args):
        with self.assertRaises(StopIteration):
            self.invoke(*args)
        a, _, report = self.bisect.call_args.args
        out = Path(a.out)
        self.assertEqual(Path(report), out / "bisect")
        self.assertEqual((out / "app.apk").read_bytes(), b"app")
        self.assertTrue((out / "builds.txt").is_file())
        return out

    def test_explicit(self):
        self.process.run.return_value.stdout = "amd64"
        self.assertEqual(self.stage(self.out, "--image", "fixture"), self.out)
        self.record.assert_called_once()
        empty = self.root / "empty"
        empty.mkdir()
        bundle = self.root / "input.apkrec"
        bundle.write_bytes(b"recording")
        self.assertEqual(self.stage(empty, "--bundle", bundle), empty)
        self.assertEqual((empty / "rec.apkrec").read_bytes(), b"recording")
        self.record.assert_called_once()

    def test_default_rerun(self):
        first = self.stage()
        recording = first / "rec.apkrec"
        recording.write_bytes(b"first")
        second = self.stage("--bundle", recording)
        self.assertNotEqual(first, second)
        self.assertEqual(second.parent, self.root / "work/bisect-check")
        self.assertEqual(recording.read_bytes(), b"first")
        self.assertEqual((second / "rec.apkrec").read_bytes(), b"first")
        self.record.assert_called_once()
        self.assertIn(str(second), self.log.getvalue())

    def test_smoke_rerun(self):
        self.process.run.return_value.stdout = "amd64"
        parent = self.root / "smoke/bisect"
        args = ("--out-parent", parent, "--image", "fixture")
        first = self.stage(*args)
        sentinel = first / "keep"
        sentinel.touch()
        second = self.stage(*args)
        self.assertEqual(first.parent, parent)
        self.assertEqual(second.parent, parent)
        self.assertNotEqual(first, second)
        self.assertTrue(sentinel.exists())
        self.assertEqual(self.record.call_count, 2)


if __name__ == "__main__":
    unittest.main()
