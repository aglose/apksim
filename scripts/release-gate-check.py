"""Offline tests of the tag proof, including a successful run with a skipped dependency."""
import runpy
import unittest
from pathlib import Path

gate = runpy.run_path(str(Path(__file__).with_name("release-gate.py")))
TAG, SHA = "v1.2.3", "a" * 40


class Proof(unittest.TestCase):
    def setUp(self):
        self.jobs = {1: set(gate["CI"]), 2: {"startup-gate"},
                     3: gate["IMAGE_LEGS"] | {"verified-release", "release-checks", "promote"}}
        self.run = {}
        self.states = {}
        self.commit = SHA
        self.relation = "ahead"
        self.branch = "diverged"

    def api(self, path):
        if path.startswith("actions/workflows/"):
            name = path.split("/")[2].split(".")[0]
            return {"workflow_runs": [dict({"id": ["", "ci", "startup-gate", "release"].index(name),
                                            "head_sha": SHA, "head_branch": TAG, "event": "push",
                                            "path": f".github/workflows/{name}.yml",
                                            "status": "completed", "conclusion": "success"}, **self.run)]}
        if path.startswith("actions/runs/"):
            jobs = [{"name": j, "conclusion": self.states.get(j, "success")}
                    for j in self.jobs[int(path.split("/")[2])]]
            return {"jobs": jobs, "total_count": len(jobs)}
        if path == "commits/refs/tags/" + TAG:
            return {"sha": self.commit}
        if path == f"compare/{SHA}...release/1.2.3?per_page=1":
            return {"status": self.branch}
        self.assertEqual(path, f"compare/{SHA}...main?per_page=1")
        return {"status": self.relation}

    def proof(self, **kwargs):
        return gate["verify"](self.api, TAG, SHA, **kwargs)

    def test_draft_and_publish(self):
        self.assertTrue(self.proof(release=3))
        self.jobs[3].remove("verified-release")
        self.assertTrue(self.proof(current=3))
        with self.assertRaises(SystemExit):
            self.proof()

    def test_missing_or_skipped(self):
        self.assertEqual(len(gate["IMAGE_LEGS"]), 20)
        for j in set.union(*self.jobs.values()) - {"promote"}:
            for result in ("skipped", "cancelled", None, "failure"):
                self.states = {j: result}
                with self.assertRaises(SystemExit):
                    self.proof()
        self.states.clear()
        self.jobs[3].remove("check (arm64, tests-2)")
        with self.assertRaises(SystemExit):
            self.proof(current=3)

    def test_runner_retry(self):
        self.run = {"conclusion": "failure", "run_attempt": 1}
        self.states = {"mac-native": "cancelled"}
        self.assertFalse(self.proof(retry_grace=True))
        self.states["linux (app)"] = "failure"
        with self.assertRaises(SystemExit):
            self.proof(retry_grace=True)
        self.run["run_attempt"] = 3
        self.states.pop("linux (app)")
        with self.assertRaises(SystemExit):
            self.proof(retry_grace=True)

    def test_wrong_run(self):
        self.run = {"status": "queued"}
        self.assertFalse(self.proof())
        self.assertFalse(gate["verify"](lambda _: {"workflow_runs": []}, TAG, SHA))
        for self.run in ({"head_sha": "b"*40}, {"event": "pull_request"}, {"head_branch": "main"},
                         {"conclusion": "cancelled"}, {"path": "other.yml"}):
            with self.assertRaises(SystemExit):
                self.proof()
        self.run = {}
        with self.assertRaises(SystemExit):
            self.proof(release=4)
        self.commit = "b"*40
        with self.assertRaises(SystemExit):
            self.proof()
        self.commit, self.relation, self.branch = SHA, "diverged", "identical"
        self.assertTrue(self.proof())  # a tag on its release branch
        self.branch = "behind"
        with self.assertRaises(SystemExit):
            self.proof()


if __name__ == "__main__":
    unittest.main()
