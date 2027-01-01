#!/usr/bin/env python3
"""Exercise Beam build cleanup with synthetic records. No agent, simulator or real APK."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FORGET = ("forget", "--all", "--site", "https://one.example", "--builds")


class BeamRetention(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        jdk = subprocess.check_output(["bash", "-c", 'ROOT=$PWD; source scripts/jdk.sh; printf %s "$JDK"'],
                                      cwd=ROOT, text=True)
        cls.java = Path(jdk) / "bin/java"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.state = self.home / "state"
        self.beam = self.state / "beam"
        self.saved = self.beam / "saved"
        self.saved.mkdir(parents=True)
        (self.beam / "config.json").write_text('{"keep-days":0,"keep-saved-days":"never"}')

    def command(self, *args, status=0):
        p = subprocess.run([self.java, f"-Duser.home={self.home}", f"-Dapksim.state={self.state}",
                            "-cp", ROOT / "work/apksim.jar", "dev.apksim.serve.Serve", "--beam", *args],
                           cwd=self.home, env={"HOME": str(self.home), "APKSIM_HOME": str(self.state)},
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, status, p.stdout + p.stderr)
        if status:
            self.assertIn("skipping build cleanup", p.stderr)
            self.assertNotIn("builds no saved session keeps were removed", p.stdout)
        return p.stdout

    def build(self, key):
        sha = key * 64
        apk = self.beam / "uploads" / (sha + ".apk")
        apk.parent.mkdir(exist_ok=True)
        apk.with_suffix(".released").write_text("1")
        files = (apk, self.beam / "cache" / sha / "marker",
                 self.state / "cache" / (apk.name + "-" + "7" * 16) / "marker")
        for path in files:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(sha)
        return files

    def save(self, key, files):
        sid = key * 12
        record = self.saved / (sid + ".json")
        record.write_text(json.dumps(dict(id=sid, sha256=files[0].stem, site="https://two.example",
                                          package="example.demo", app="Demo", saved=1, lastUsed=1)))
        data = self.state / "cache/data/example.demo" / ("k" + sid + "-0") / "data"
        data.parent.mkdir(parents=True)
        data.write_text(sid)
        return record, data

    def kept(self, files):
        for path in files:
            self.assertEqual(path.read_text(), files[0].stem)

    def gone(self, files):
        for path in files:
            self.assertFalse(path.exists(), path)

    def test_truncated(self):
        held, unused = self.build("a"), self.build("b")
        record, data = self.save("1", held)
        original = record.read_bytes()
        self.assertIn("0 erased, 0 skipped", self.command(*FORGET))
        self.kept(held)
        self.gone(unused)

        record.write_bytes(original[:-5])
        self.command(*FORGET, status=1)
        self.kept(held)
        self.assertEqual(record.read_bytes(), original[:-5])
        self.assertEqual(data.read_text(), record.stem)

    def test_mixed_and_repaired(self):
        held, other, unused = self.build("a"), self.build("b"), self.build("c")
        record, data = self.save("1", held)
        good, _ = self.save("2", other)
        original = json.loads(record.read_text())
        for bad in ([], {"sha256": held[0].stem}, dict(original, id=good.stem),
                    {"id": record.stem}, dict(original, sha256="bad")):
            with self.subTest(bad=bad):
                record.write_text(json.dumps(bad))
                self.command("sweep", status=1)
                for files in (held, other, unused):
                    self.kept(files)
        self.assertIn(good.stem, self.command("saved"))
        self.assertEqual(data.read_text(), record.stem)
        record.write_text(json.dumps(original))
        (self.saved / "notes.json").write_text("{")
        self.command("sweep")
        self.kept(held)
        self.kept(other)
        self.gone(unused)

    def test_expiry(self):
        (self.beam / "config.json").write_text('{"keep-days":0,"keep-saved-days":0}')
        held, due = self.build("a"), self.build("b")
        record, data = self.save("1", held)
        expired = self.save("2", due)
        original = json.loads(record.read_text())
        del original["sha256"]
        record.write_text(json.dumps(original))
        self.command("sweep", status=1)
        self.gone(expired)  # valid saves still expire
        self.assertEqual(data.read_text(), record.stem)
        self.assertTrue(record.exists())
        self.kept(held)
        self.kept(due)

    def test_io_errors(self):
        unused = self.build("a")
        # A record that cannot be read and a directory that cannot be listed, even when run as root.
        record = self.saved / ("1" * 12 + ".json")
        record.mkdir()
        self.command("sweep", status=1)
        self.kept(unused)
        record.rmdir()
        self.saved.rmdir()
        self.saved.write_text("not a directory")
        self.command("sweep", status=1)
        self.kept(unused)
        self.saved.unlink()
        self.command("sweep")  # no saved directory yet
        self.gone(unused)


if __name__ == "__main__":
    unittest.main()
