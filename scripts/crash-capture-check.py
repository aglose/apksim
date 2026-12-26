#!/usr/bin/env python3
"""Check fatal cleanup in disposable JVMs after scripts/build.sh. No APK, device or network."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]


class CrashCapture(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name).resolve()
        cls.env = dict(PATH=os.environ["PATH"], HOME=str(cls.root), TMPDIR=str(cls.root))
        jdk = Path(subprocess.check_output(
            ["bash", "-ec", 'ROOT=$PWD; source scripts/jdk.sh; echo "$JDK"'], cwd=ROOT, text=True).strip())
        cls.java = jdk / "bin/java"
        cls.cp = os.pathsep.join(map(str, [cls.root, ROOT / "work/apksim.jar", ROOT / "work/runtime/lib/*"]))
        sources = (ROOT / "scripts/crash-capture").glob("*.java")
        subprocess.run([jdk / "bin/javac", "--release", "22", "-cp", cls.cp, "-d", cls.root, *sources],
                       cwd=cls.root, env=cls.env, check=True, timeout=30)

    def run_case(self, stage, state, status):
        folder = self.root / (stage + "-" + state)
        folder.mkdir()
        result = subprocess.run([self.java, "-Djava.awt.headless=true", f"-Duser.home={folder}",
                                 f"-Djava.io.tmpdir={folder}", "-cp", self.cp, "dev.apksim.CrashCapture",
                                 stage, state], cwd=folder, env=self.env, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, status, result.stderr)
        return folder

    def check_tail(self, log):
        self.assertEqual(len(log["entries"]), 1)
        entry = log["entries"][0]
        self.assertEqual(entry["request"]["url"], "http://synthetic.invalid/tail")
        self.assertEqual(entry["response"]["status"], 200)
        self.assertEqual(entry["response"]["content"]["text"], "TAIL")
        self.assertEqual(len(log["_apksimConnections"]), 1)

    def test_fatal(self):
        for stage in ("startup", "running"):
            for state in ("normal", "interrupted"):
                with self.subTest(stage=stage, state=state):
                    folder = self.run_case(stage, state, 10)
                    with zipfile.ZipFile(folder / "123456abcdef.apkrec") as bundle:
                        self.assertIn("synthetic failure", json.loads(bundle.read("manifest.json"))["crash"])
                        log = json.loads(bundle.read("network.har"))["log"]
                    with self.subTest(save="crash"):
                        self.check_tail(log)
                    if stage == "running":
                        with self.subTest(save="prior"):
                            self.assertTrue((folder / "prior.apkrec").is_file(), "previous save never published")
                            with zipfile.ZipFile(folder / "prior.apkrec") as prior:
                                self.assertEqual(json.loads(prior.read("manifest.json"))["device"]["name"], "prior")

    def test_standalone(self):
        for state in ("normal", "interrupted"):
            with self.subTest(state=state):
                folder = self.run_case("standalone", state, 10)
                self.check_tail(json.loads((folder / "out.har").read_bytes())["log"])

    def test_keep_running(self):
        folder = self.run_case("keep", "interrupted", 0)
        self.assertFalse(list(folder.glob("*.apkrec")))


if __name__ == "__main__":
    unittest.main()
