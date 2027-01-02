"""Check routing, the health latch and missed failures without a GitHub runner."""
import json
import os
import tempfile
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
        self.assertEqual(pr["subset"](paths), ["app", "timing", "serve", "replay", "suites"])
        self.assertEqual(pr["subset"](["apksim/" + p for p in paths[:2]] + paths[2:]), pr["subset"](paths))
        for path in ("apksim/apksim", "apksim/native/elfloader.c", "native/elfloader.c", "apksim", ".github/workflows/release.yml", java + "Main.java",
                     java + "dex/Probes.java", java + "health/ShadowSimPackageManager.java", "unknown",
                     "scripts/swipe-check.py\nother"):
            self.assertEqual(pr["subset"](paths + [path]), all_legs)
        self.assertEqual(pr["subset"]([]), all_legs)

    def test_cross_subsystem_checks(self):
        # The first attempt of run 51100803775 failed replay on this diff. Its retry passed.
        self.assertEqual(pr["subset"](["scripts/crossapp-check.py"]), ["app", "replay", "suites", "tools"])
        self.assertEqual(pr["subset"](["scripts/instrument-check.py"]), ["app", "replay", "suites"])
        for path in ("ble/Ble.java", "wear/HealthServices.java", "health/Store.java", "camera/FakeCamera.java"):
            self.assertIn("replay", pr["subset"]([java + path]))  # scene-check.sh across devices
        for test in ("Bluetooth", "NullBinding", "Thermal"):
            path = "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/" + test + "Test.kt"
            self.assertIn("replay", pr["subset"]([path]))  # coverage-check.py
        for pattern, extra in pr["RULES"].items():
            self.assertTrue(set(extra.split()) <= set(all_legs), pattern)

    def test_health(self):
        rows = [{"status": "queued"}, {"status": "completed", "conclusion": "cancelled"}]
        with patch.dict(pr["healthy"].__globals__, api=lambda path: {"workflow_runs": rows}):
            self.assertFalse(pr["healthy"]())
            rows.append({"status": "completed", "conclusion": "failure"})
            self.assertFalse(pr["healthy"]())
            rows.insert(0, {"status": "completed", "conclusion": "success"})
            self.assertTrue(pr["healthy"]())

    def test_opt_in(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "out"
            def plan(event="pull_request", mode="enabled", internal="true", health=True, attempt="1"):
                out.write_text("")
                with patch.dict(os.environ, GITHUB_OUTPUT=str(out), GITHUB_EVENT_NAME=event, FAST_PR_MODE=mode,
                                BASE="base", HEAD_SHA="head", INTERNAL=internal, GITHUB_RUN_ATTEMPT=attempt), patch.dict(
                                    pr["plan"].__globals__, healthy=lambda: health), patch(
                                        "subprocess.check_output", return_value=b"scripts/swipe-check.py\0"):
                    pr["plan"]()
                return dict(line.split("=", 1) for line in out.read_text().splitlines())

            self.assertEqual(json.loads(plan()["legs"]), ["app", "timing", "replay", "suites"])
            self.assertEqual(plan(mode="")["pilot"], "true")
            for case in (plan(attempt="2"), plan(mode=""), plan(internal="false"), plan(health=False),
                         plan("push"), plan("workflow_dispatch")):
                self.assertEqual(json.loads(case["legs"]), all_legs)

    def test_recheck(self):
        with tempfile.TemporaryDirectory() as d:
            summary = Path(d) / "summary"
            legs = json.dumps(pr["subset"](["scripts/crossapp-check.py"]))
            with patch.dict(os.environ, LEGS=legs, PROPOSED=legs, GITHUB_STEP_SUMMARY=str(summary)):
                with patch.dict(pr["report"].__globals__, healthy=lambda: False):
                    with self.assertRaisesRegex(SystemExit, "Main health changed"):
                        pr["report"]()
                    self.assertFalse(summary.exists())
                with patch.dict(pr["report"].__globals__, healthy=lambda: True):
                    pr["report"]()
                    self.assertIn("Reduced Linux matrix: app, replay, suites, tools", summary.read_text())

    def test_shadow(self):
        jobs = [dict(name=x, conclusion="success", completed_at="2026-12-20T10:00:00Z")
                for x in ("changes", "build", "instrument-checks", "quick-checks", "minified",
                          "linux-minified", "linux (app)", "linux (replay)", "linux (suites)", "linux (tools)")]
        def report():
            return pr["comparison"](jobs, ["app", "replay", "suites"], ["app", "replay", "suites", "tools"])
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
