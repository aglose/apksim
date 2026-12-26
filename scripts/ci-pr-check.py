"""Check routing, the health latch and missed failures without a GitHub runner."""
import os
import runpy
import unittest
from pathlib import Path
from unittest.mock import patch

pr = runpy.run_path(str(Path(__file__).with_name("ci-pr.py")))
all_legs = pr["LEGS"]
java = "runtime/src/main/java/dev/apksim/"


class Selection(unittest.TestCase):
    def test_selection(self):
        paths = ["scripts/swipe-check.py", "scripts/serve-check.py", "docs/beam.md"]
        self.assertEqual(pr["subset"](paths), ["app", "timing", "serve", "suites"])
        for path in ("native/elfloader.c", "apksim", ".github/workflows/release.yml", java + "Main.java",
                     java + "dex/Probes.java", java + "health/ShadowSimPackageManager.java", "unknown",
                     "scripts/swipe-check.py\nother"):
            self.assertEqual(pr["subset"](paths + [path]), all_legs)
        self.assertEqual(pr["subset"]([]), all_legs)

    def test_health(self):
        rows = [{"status": "queued"}, {"status": "completed", "conclusion": "cancelled"}]
        with patch.dict(pr["healthy"].__globals__, api=lambda path: {"workflow_runs": rows}):
            self.assertFalse(pr["healthy"]())
            rows.append({"status": "completed", "conclusion": "failure"})
            self.assertFalse(pr["healthy"]())
            rows.insert(0, {"status": "completed", "conclusion": "success"})
            self.assertTrue(pr["healthy"]())

    def test_shadow(self):
        jobs = [dict(name=x, conclusion="success", completed_at="2026-12-20T10:00:00Z")
                for x in ("changes", "build", "instrument-checks", "quick-checks", "minified",
                          "linux-minified", "linux (app)", "linux (suites)", "linux (tools)")]
        def report():
            return pr["comparison"](jobs, ["app", "suites"], ["app", "suites", "tools"])
        with patch.dict(os.environ, AFFECTED="false"):
            jobs[-1]["completed_at"] = "2026-12-20T10:03:00Z"
            self.assertIn("180s earlier", report())
            jobs[-1]["conclusion"] = "failure"
            self.assertIn("MISSED FAILURE", report())
            jobs[-2]["conclusion"] = "failure"
            self.assertIn("subset also blocked", report())
            jobs.pop(-2)
            self.assertIn("incomplete", report())


if __name__ == "__main__":
    unittest.main()
