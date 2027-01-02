#!/usr/bin/env python3
"""store-jars.py on jars made here: entries stored with the same order, dates, modes and bytes; a signed jar, a damaged one
and a folder without jars refused, and nothing left behind. No simulator, no network."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

TOOL = Path(__file__).with_name("store-jars.py")


def run(folder):
    return subprocess.run([sys.executable, "-I", TOOL, folder], capture_output=True, text=True)


def jar(path, *names):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.comment = b"kept"
        for i, name in enumerate(names):
            e = zipfile.ZipInfo(name, (2001, 2, 3, 4, 5, 2 * i))
            e.compress_type, e.external_attr = zipfile.ZIP_DEFLATED, 0o100755 << 16
            z.writestr(e, b"" if name.endswith("/") else name.encode() * 500)


def entries(path):
    with zipfile.ZipFile(path) as z:
        return z.comment, [(e.filename, e.date_time, e.external_attr, e.CRC, z.read(e)) for e in z.infolist()]


class StoreJars(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def test_stores(self):
        (self.root / "lib").mkdir()
        path = self.root / "lib/a.jar"
        jar(path, "META-INF/MANIFEST.MF", "z/", "z/Z.class", "a/A.class")
        path.chmod(0o644)
        before = entries(path)
        os.symlink("a.jar", self.root / "lib/link.jar")
        self.assertEqual(run(self.root).returncode, 0)
        self.assertEqual(entries(path), before)
        with zipfile.ZipFile(path) as z:
            self.assertEqual({e.compress_type for e in z.infolist()}, {zipfile.ZIP_STORED})
        self.assertTrue((self.root / "lib/link.jar").is_symlink())
        self.assertEqual(path.stat().st_mode & 0o777, 0o644)
        once = path.read_bytes()
        self.assertEqual(run(self.root).returncode, 0)
        self.assertEqual(path.read_bytes(), once)

    def refused(self, path, why):
        before = path.read_bytes()
        result = run(self.root)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(why, result.stderr)
        self.assertEqual(path.read_bytes(), before)
        self.assertEqual(os.listdir(self.root), [path.name])

    def test_signed(self):
        jar(self.root / "s.jar", "META-INF/X.SF", "a/A.class")
        self.refused(self.root / "s.jar", "is signed")

    def test_damaged(self):
        path = self.root / "d.jar"
        jar(path, "a/A.class")
        data = bytearray(path.read_bytes())
        data[45] ^= 0xFF  # in the first entry's bytes
        path.write_bytes(data)
        self.refused(path, "rror")

    def test_no_jars(self):
        self.assertNotEqual(run(self.root).returncode, 0)


if __name__ == "__main__":
    unittest.main()
