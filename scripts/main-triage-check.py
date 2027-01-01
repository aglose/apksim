"""Exercise main triage against synthetic Actions responses, without a token or a webhook."""
import io
import json
import os
import runpy
import unittest
from pathlib import Path
from unittest.mock import patch

triage = runpy.run_path(str(Path(__file__).with_name("main-triage.py")))
inspect = triage["inspect"]


def row(i, result):
    return dict(id=i, head_sha="a"*40, run_attempt=1, status="completed", conclusion=result, event="push")


def job(name, result, step="Checks"):
    return dict(id=10, name=name, conclusion=result, steps=[dict(name=step, conclusion=result)])


class Triage(unittest.TestCase):
    def setUp(self):
        self.rows = [row(3, "cancelled"), row(2, "failure"), row(1, "success")]
        self.jobs = [job("linux-smoke", "failure"), job("linux (app)", "failure")]
        self.previous = self.jobs
        self.annotations = []
        ctx = patch.dict(inspect.__globals__, api=self.api)
        ctx.start()
        self.addCleanup(ctx.stop)

    def api(self, path):
        if "annotations" in path:
            return self.annotations
        if "jobs?" in path:
            jobs = self.previous if "/1/jobs" in path else self.jobs
            return dict(total_count=len(jobs), jobs=jobs)
        return dict(workflow_runs=self.rows)

    def test_suppressed(self):
        self.assertIsNone(inspect("ci", (1, 1)))
        self.assertIsNone(inspect("ci", (2, 2)))
        self.rows.insert(0, row(4, "success"))
        self.assertIsNone(inspect("ci"))
        self.rows = []
        self.assertEqual(inspect("ci")["state"], "unverified")

    def test_same_step_different_push(self):
        self.rows[-1] = row(1, "failure")
        self.assertEqual(inspect("ci", (2, 1))["run"], 2)
        self.assertEqual(inspect("ci")["jobs"], ["linux (app)"])
        self.previous = [job("linux (app)", "failure", "Build")]
        self.assertEqual(inspect("ci", (2, 1))["state"], "check failure")

    def test_mixed(self):
        self.jobs = [job("mac-native", "cancelled")]
        self.assertEqual(inspect("ci")["state"], "needs inspection")
        self.annotations = [{"message": "not acquired by Runner of type hosted"}]
        self.assertIsNone(inspect("ci", (2, 1)))
        self.assertEqual(inspect("ci")["state"], "runner capacity")
        self.jobs.append(job("linux (app)", "failure"))
        self.assertEqual(inspect("ci", (2, 1))["state"], "check failure")
        self.jobs = [job("mac-native", "failure")]
        self.assertEqual(inspect("ci", (2, 1))["state"], "check failure")
        self.jobs = [job("visual-diff", "failure")]
        self.assertEqual(inspect("ci")["state"], "advisory")
        self.assertIsNone(inspect("ci", (2, 1)))
        self.jobs = [job("changes", "failure")]
        self.assertEqual(inspect("ci")["state"], "privacy or policy")

    def test_payload(self):
        run = dict(self.rows[1], name="ci", head_branch="main", head_repository={"full_name": triage["REPO"]})
        with patch.dict(os.environ, GITHUB_EVENT_PATH="event", MAIN_TRIAGE_URL="https://example.invalid/"), \
                patch("urllib.request.urlopen") as send:
            send.return_value.__enter__.return_value.status = 200
            for event in ("pull_request", "workflow_dispatch", "push"):
                run["event"] = event
                with patch("builtins.open", return_value=io.StringIO(json.dumps({"workflow_run": run}))):
                    triage["notify"]()
            send.assert_called_once()
            self.assertEqual(json.loads(send.call_args[0][0].data), {"workflow": "ci", "run": "2"})


if __name__ == "__main__":
    unittest.main()
