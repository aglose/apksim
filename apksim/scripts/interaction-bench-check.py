#!/usr/bin/env python3
"""Offline checks for interaction-bench.py. Replace the APK download and journey process only."""
import hashlib
import importlib.util
import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

import corpus
import corpus_journeys
import journey

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("bench", HERE / "interaction-bench.py")
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)
TASK = HERE / "journeys/opencalculator/multiply.json"
STEPS = json.loads(TASK.read_bytes())["steps"]


def junit(failed=None, message="the app stopped answering"):
    """Mirror journey.py's numbering, failure and skip rules without launching the app."""
    count = len(STEPS)
    suite = ET.Element("testsuite", name="multiply", tests=str(count), failures=str(int(bool(failed))),
                       skipped=str(count - failed if failed else 0), time="1.000")
    for n, step in enumerate(STEPS, 1):
        skipped = failed and n > failed
        case = ET.SubElement(suite, "testcase", classname="journey.multiply",
                             name=f"{n:02d} {journey.describe(step)}", time="0.000" if skipped else "0.125")
        if n == failed:
            ET.SubElement(case, "failure", message=message).text = message
        elif skipped:
            ET.SubElement(case, "skipped", message="after failure")
    return ET.tostring(suite)


class Check(unittest.TestCase):
    def test_incomplete_or_inconsistent_evidence(self):
        xml = junit()
        for code, raw in [(2, xml), (1, xml), (0, junit(2)), (0, b""), (0, xml[:-12]),
                          (0, xml.replace(b"01 tap", b"01 type", 1)),
                          (0, xml.replace(b"02 tap", b"01 tap", 1)),
                          (0, xml.replace(b"0.125", b"nan", 1)),
                          (0, xml.replace(b"0.125", b"-1.0", 1))]:
            with self.subTest(code=code, raw=raw[:200]):
                result = bench.classify(code, raw, STEPS)
                self.assertEqual(result["result"], "blocked")
                self.assertEqual(result["step_ms"], [])
        failed = bench.classify(1, junit(2), STEPS)
        self.assertEqual((failed["result"], failed["step"]), ("failed", 2))
        self.assertEqual(failed["step_ms"], [125, 125] + [0] * (len(STEPS) - 2))

    def test_control_requires_the_injected_failure(self):
        control = json.loads(TASK.read_bytes())["steps"]
        control[-1]["expect"].append(bench.SENTINEL)
        why = journey.expect(lambda cmd: "", bench.SENTINEL, 0)
        other = f"expected 'another label' on screen after 1 s; it shows {[bench.SENTINEL]}"
        for code, xml in [(0, junit()), (2, b""), (1, junit(1, why)), (1, junit(len(STEPS))),
                          (1, junit(len(STEPS), other)), (0, junit(len(STEPS), why))]:
            with self.subTest(code=code, xml=xml):
                self.assertFalse(bench.classify(code, xml, control, control=True)["detected"])

    @unittest.skipUnless(hasattr(os, "killpg"), "POSIX process groups")
    def test_timeout_reaps_only_the_journey_group(self):
        with patch.object(subprocess, "Popen") as launch, patch.object(os, "killpg") as kill:
            proc = launch.return_value
            proc.pid = 321
            proc.returncode = None
            proc.wait.side_effect = [subprocess.TimeoutExpired("journey.py", 120), -signal.SIGKILL]
            self.assertEqual(bench.run_journey(["journey.py"], {}), 124)
            self.assertTrue(launch.call_args.kwargs["start_new_session"])
            kill.assert_called_once_with(proc.pid, signal.SIGKILL)
            self.assertEqual(proc.wait.call_count, 2)

    def invoke(self, expected, mode="ok", engine="both"):
        with tempfile.TemporaryDirectory() as tmp:
            apk, out = Path(tmp) / "fixture.apk", Path(tmp) / "bench.json"
            apk.write_bytes(b"fixture")
            # Isolate this task even if the public catalog later gains another calculator journey.
            specs = Path(tmp) / "journeys"
            task = specs / "opencalculator" / TASK.name
            task.parent.mkdir(parents=True)
            task.write_bytes(TASK.read_bytes())
            calls, homes = [], set()

            def fake_run(command, env):
                self.assertEqual(Path(command[1]).name, "journey.py")
                self.assertEqual(command[command.index("--start") + 1], "launch")
                self.assertIn("--no-network", command)
                self.assertNotIn("--no-sandbox", command)
                self.assertEqual(env["APKSIM_NO_DEFAULTS"], "1")
                self.assertEqual(env["APKSIM_STANDBY"], "0")
                self.assertNotIn(env["APKSIM_HOME"], homes)
                homes.add(env["APKSIM_HOME"])
                steps = json.loads(Path(command[2]).read_bytes())["steps"]
                control = steps[-1]["expect"][-1] == bench.SENTINEL
                if control:
                    steps[-1]["expect"].pop()
                self.assertEqual(steps, STEPS)
                calls.append((command[command.index("--engine") + 1], control))
                xml = Path(command[command.index("--xml") + 1])
                if control and mode != "false pass":
                    why = journey.expect(lambda cmd: "", bench.SENTINEL, 0)
                    xml.write_bytes(junit(len(STEPS), why + " UNPUBLISHED"))
                    return 1
                if mode == "one failure" and len(calls) == 2:
                    xml.write_bytes(junit(2))
                    return 1
                if mode == "missing xml":
                    return 0
                elapsed = b"0.125" if calls.count(calls[-1]) == 1 else b"0.225"
                xml.write_bytes(junit().replace(b"0.125", elapsed))
                return 124 if mode == "timeout" else 0

            fetch = (None, "UNPUBLISHED") if mode == "unavailable" else (str(apk), None)
            args = ["interaction-bench.py", "--only", "opencalculator", "--engine", engine,
                    "--runs", "2", "--json", str(out)]
            log = io.StringIO()
            with patch.object(corpus_journeys, "SPECS", specs), patch.object(corpus, "fetch", return_value=fetch), \
                    patch.object(bench, "run_journey", fake_run), \
                    patch.object(sys, "argv", args), redirect_stdout(log), redirect_stderr(log):
                try:
                    status = bench.main()
                except SystemExit as e:
                    status = e.code
            self.assertEqual(status or 0, expected, log.getvalue())
            self.assertEqual(task.read_bytes(), TASK.read_bytes())
            raw = out.read_text()
            self.assertNotIn("UNPUBLISHED", raw)
            self.assertNotIn(tmp, raw)
            report = json.loads(raw)
            self.assertTrue(report["complete"])
            return report, calls

    def test_engine_matrix_and_provenance(self):
        report, calls = self.invoke(0)
        self.assertEqual(report["format"], "apksim-interaction/1")
        self.assertEqual(report["runs"], 2)
        for key in ("apksim", "scripts/journey.py", "scripts/interaction-bench.py"):
            self.assertEqual(report["files"][key], hashlib.sha256((HERE.parent / key).read_bytes()).hexdigest())
        self.assertCountEqual([r["engine"] for r in report["results"]], ["apksim", "art"])
        self.assertEqual([engine for engine, control in calls if not control], ["apksim", "art", "art", "apksim"])
        apps = json.loads((HERE / "corpus.json").read_bytes())["apps"]
        sha = next(a["sha256"] for a in apps if a["name"] == "opencalculator")
        for row in report["results"]:
            self.assertEqual((row["app"], row["task"]), ("opencalculator", "multiply"))
            self.assertEqual(row["sha256"], sha)
            self.assertEqual(row["revision"], hashlib.sha256(TASK.read_bytes()).hexdigest())
            self.assertCountEqual([control for engine, control in calls if engine == row["engine"]],
                                  [False, False, True])
            self.assertTrue(row["control"]["detected"])
            self.assertEqual(row["control"]["step"], len(STEPS))
            self.assertEqual(len(row["attempts"]), 2)
            for attempt, ms in zip(row["attempts"], (125, 225)):
                self.assertEqual(attempt["result"], "passed")
                self.assertEqual(attempt["step_ms"], [ms] * len(STEPS))
            self.assertEqual(row["median_ms"], 175 * len(STEPS))

    def test_failures_do_not_earn_a_time(self):
        for mode in ("false pass", "missing xml", "unavailable", "one failure", "timeout"):
            with self.subTest(mode=mode):
                report, calls = self.invoke(1, mode, "art")
                row, = report["results"]
                self.assertEqual(row["engine"], "art")
                self.assertIsNone(row["median_ms"])
                if mode == "unavailable":
                    self.assertFalse(calls)
                if mode in ("timeout", "missing xml"):
                    for attempt in row["attempts"]:
                        self.assertEqual(attempt["result"], "blocked")
                        self.assertGreaterEqual(attempt["wall_ms"], 0)
                if mode == "one failure":
                    self.assertEqual([a["result"] for a in row["attempts"]], ["passed", "failed"])
                if mode == "false pass":
                    self.assertFalse(row["control"]["detected"])


if __name__ == "__main__":
    unittest.main()
