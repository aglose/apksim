#!/usr/bin/env python3
"""Check beam forget --all --builds and beam sweep on made-up saves, without an agent or simulator."""
import fcntl
import json
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SITE = "https://one.example"
OTHER = "https://two.example"


class BeamForget(unittest.TestCase):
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
        self.uploads = self.beam / "uploads"
        self.saved.mkdir(parents=True)
        self.uploads.mkdir()
        self.now = int(time.time() * 1000)

    def command(self, *args, status=0):
        p = subprocess.run([self.java, f"-Duser.home={self.home}", f"-Dapksim.state={self.state}",
                            "-cp", ROOT / "work/apksim.jar", "dev.apksim.serve.Serve", "--beam", *args],
                           cwd=self.home, env={"HOME": str(self.home), "APKSIM_HOME": str(self.state)},
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, status, p.stdout + p.stderr)
        return p.stdout + p.stderr

    def build(self, key, released=True):
        sha = key * 64
        apk = self.uploads / (sha + ".apk")
        apk.write_text(key)
        if released:
            apk.with_suffix(".released").write_text("1")
        return apk

    def save(self, key, apk, site=SITE, app="Demo", fresh=False):
        sid = key * 12
        rec = dict(id=sid, site=site, app=app, package="example.demo", sha256=apk.stem,
                   lastUsed=self.now if fresh else 1)
        record = self.saved / (sid + ".json")
        record.write_text(json.dumps(rec))
        slot = self.state / "cache/data/example.demo" / ("k" + sid + "-0")
        slot.mkdir(parents=True)
        (slot / "data").write_text(sid)
        return record, slot

    def test_match(self):
        shared = self.build("a")
        unique = self.build("b")
        first = self.save("1", shared)
        second = self.save("2", unique, fresh=True)
        other = self.save("3", shared, site=OTHER)
        fresh = self.build("c")
        excluded = self.save("4", fresh, app="Different", fresh=True)
        out = self.command("forget", "--all", "--site", SITE, "--app", "Dem", "--builds")
        self.assertIn("2 erased, 0 skipped", out)
        for path in (*first, *second, unique):
            self.assertFalse(path.exists(), path)
        for path in (*other, shared, *excluded, fresh):
            self.assertTrue(path.exists(), path)
        # Only the usual sweep expires the other site's save. Its build then gets the keep-days hold.
        self.command("sweep")
        for path in other:
            self.assertFalse(path.exists(), path)
        for path in (shared, *excluded, fresh):
            self.assertTrue(path.exists(), path)

    def test_no_match(self):
        (self.beam / "config.json").write_text('{"keep-saved-days":0,"keep-days":0}')
        held = self.build("a")
        record, slot = self.save("1", held, fresh=True)
        unused = self.build("b")
        recent = self.build("c", released=False)
        out = self.command("forget", "--all", "--site", OTHER, "--builds")
        self.assertIn("0 erased, 0 skipped", out)
        self.assertFalse(unused.exists())
        self.assertTrue(recent.exists())  # grace for a start without a release marker
        self.assertTrue(record.exists())
        self.assertEqual((slot / "data").read_text(), "1" * 12)
        self.assertTrue(held.exists())
        self.command("sweep")
        for path in (record, slot, held):
            self.assertFalse(path.exists(), path)

    def test_open_save(self):
        (self.beam / "config.json").write_text('{"keep-saved-days":"never"}')
        held = self.build("a")
        record, slot = self.save("1", held)
        other = self.build("b")
        untouched = self.save("2", other, app="Different")
        busy = self.build("c")
        running = self.save("3", busy)
        with record.with_suffix(".lock").open("w+") as lock, (running[1] / ".lock").open("w") as slot_lock:
            fcntl.lockf(lock, fcntl.LOCK_SH)
            fcntl.lockf(slot_lock, fcntl.LOCK_EX)
            out = self.command("forget", "--all", "--app", "Demo", "--builds", status=1)
            self.assertIn("0 erased, 2 skipped", out)
            self.assertEqual(out.count("it is open"), 2)
        self.command("sweep")
        for path in (record, slot, held, *running, busy, *untouched, other):
            self.assertTrue(path.exists(), path)
        self.command("forget", "--all", "--app", "Demo", "--builds")
        for path in (record, slot, held, *running, busy):
            self.assertFalse(path.exists(), path)
        for path in (*untouched, other):
            self.assertTrue(path.exists(), path)

    def test_agent_running(self):
        apk = self.build("a")
        save = self.save("1", apk)
        unused = self.build("b")
        with (self.beam / "agent.lock").open("w") as lock:
            fcntl.lockf(lock, fcntl.LOCK_EX)
            out = self.command("forget", "--all", "--builds", status=1)
            self.assertIn("the agent is running", out)
        for path in (*save, apk, unused):
            self.assertTrue(path.exists(), path)


if __name__ == "__main__":
    unittest.main()
