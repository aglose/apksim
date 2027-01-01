"""Offline compatibility dashboard checks. No GitHub, APKs or credential access."""
import io
import json
import subprocess
import tempfile
import unittest
import zipfile
from copy import deepcopy
from pathlib import Path
from unittest.mock import patch

import compatibility as c
import journey


def archive(report):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        z.writestr("corpus-run.json", json.dumps(report))
        z.writestr("corpus-run.txt", "UNPUBLISHED")
    return buf.getvalue()


class DashboardTest(unittest.TestCase):
    def test_manifest_across_android_move(self):
        with patch.object(c.subprocess, "run") as probe, patch.object(
                c.subprocess, "check_output", return_value=b'{"apps": []}') as show:
            for rc, folder in [(1, "scripts"), (0, "apksim/scripts")]:
                commit = str(rc + 3) * 40
                probe.return_value.returncode = rc
                c.manifest(commit)
                self.assertEqual(show.call_args.args[0][-1], f"{commit}:{folder}/corpus.json")
        c.scripts_at.cache_clear()

    def setUp(self):
        self.seed = json.loads((c.SOURCE / "seed.json").read_text())
        self.apps = self.seed["apps"]
        self.report = deepcopy(self.seed)
        self.report["apksim"] = self.seed["apksim"][:7]
        self.run = dict(event="schedule", path=".github/workflows/corpus.yml", head_branch="main",
                        head_sha=self.seed["apksim"], repository={"full_name": c.REPO},
                        head_repository={"full_name": c.REPO}, status="completed", conclusion="failure",
                        id=7, run_attempt=1, run_started_at="2026-01-01T00:00:00Z", updated_at="2027-01-01T00:00:00Z")
        self.artifact = dict(id=8, workflow_run=dict(id=7, head_sha=self.seed["apksim"], head_branch="main"),
                             expired=False, name="corpus-run-report", created_at=self.report["generated"], size_in_bytes=5000)

    def normalize(self):
        return c.normalize(self.report, self.seed["apksim"], self.seed["run"], self.seed["attempt"], self.apps)

    def test_reject_incomplete_or_mismatched(self):
        for field, invalid in [("seconds", 5), ("apksim", "0000000"), ("host", "darwin-arm64"),
                               ("apps", self.apps[1:]), ("apps", self.apps[:-1] + self.apps[:1])]:
            with self.subTest(field=field), patch.dict(self.report, {field: invalid}), self.assertRaises(ValueError):
                self.normalize()
        for key, invalid in [("sha256", "0"*64), ("result", "skipped"), ("rerun", "skipped"),
                             ("firstFrameMs", "unknown"), ("result", "not-a-result")]:
            with self.subTest(key=key), patch.dict(self.report["apps"][0], {key: invalid}), self.assertRaises(ValueError):
                self.normalize()

    def test_privacy_and_seed(self):
        self.report["apps"][0].update(detail="UNPUBLISHED", gaps=["UNPUBLISHED"], stack="UNPUBLISHED")
        self.assertEqual(self.normalize(), self.seed)
        self.assertNotIn("UNPUBLISHED", json.dumps(self.normalize()))

    def test_trust(self):
        self.assertTrue(c.eligible(self.run))
        self.assertTrue(c.eligible(dict(self.run, event="push")))
        for field, value in [("event", "workflow_dispatch"), ("head_branch", "topic"),
                             ("head_repository", {"full_name": "fork"}), ("path", "other"),
                             ("status", "queued"), ("conclusion", "cancelled")]:
            self.assertFalse(c.eligible(dict(self.run, **{field: value})))
        with self.assertRaises(ValueError):
            c.download(self.run, dict(self.artifact, created_at="2025-04-01T00:00:00Z"))

    def test_regression_vs_collection_failure(self):
        steps = [dict(name="Launch every app", conclusion="success"), dict(name="Apps that dropped", conclusion="failure")]
        jobs = dict(jobs=[dict(name="launch", steps=steps, conclusion="failure")])

        def api(path):
            return {"artifacts?name=corpus-run-report&per_page=100": json.dumps(dict(artifacts=[self.artifact])),
                    "runs/7": json.dumps(self.run), "runs/7/attempts/1/jobs": json.dumps(jobs),
                    "artifacts/8/zip": archive(self.report)}[path]

        with patch.object(c, "api", api), patch.object(c, "manifest", return_value=self.apps):
            self.assertEqual(c.refresh([])[0]["run"], 7)
            steps.insert(1, dict(name="Run reviewed journeys twice", conclusion="failure"))
            self.assertEqual(c.download(self.run, self.artifact)["run"], 7)
            steps[1]["name"] = "Unexpected collection error"
            with self.assertRaises(ValueError):
                c.download(self.run, self.artifact)
            steps.pop(1)
            steps[0]["conclusion"] = "failure"
            with self.assertRaises(ValueError):
                c.download(self.run, self.artifact)

    def test_recover_published_history(self):
        data = dict(schemaVersion=1, runs=[self.seed])
        with patch.object(c.subprocess, "check_output") as fetch, patch.object(c, "manifest", return_value=self.apps):
            fetch.return_value = b"missing404"
            self.assertEqual(c.previous(), [])
            fetch.return_value = json.dumps(data).encode() + b"200"
            self.assertEqual(c.previous(), [self.seed])
            fetch.return_value = b"unavailable503"
            with self.assertRaises(ValueError):
                c.previous()
            data["schemaVersion"] = 2
            fetch.return_value = json.dumps(data).encode() + b"200"
            with self.assertRaises(ValueError):
                c.previous()

    @patch("sys.stdout", new_callable=io.StringIO)
    def test_first_deploy_and_explicit_recovery(self, output):
        with tempfile.TemporaryDirectory() as d, patch.object(c, "previous", return_value=[]) as previous, \
                patch.object(c, "refresh", side_effect=OSError("unavailable")) as refresh, \
                patch("sys.argv", ["compatibility.py", "--refresh", "--out", d]) as argv:
            c.main()
            self.assertEqual(json.loads((Path(d) / "results.json").read_text())["runs"], [self.seed])
            self.assertIn("verified seed", output.getvalue())
            previous.reset_mock()
            argv.append("--rebuild-history")
            with self.assertRaises(OSError):
                c.main()
            refresh.side_effect = lambda runs: runs
            c.main()
            previous.assert_not_called()

    def test_journey_evidence(self):
        raw = (c.journeys.SPECS / "jitsi/room.json").read_bytes()
        task = dict(id="room", revision=c.journeys.validate(raw)["revision"], title="UNPUBLISHED",
                    attempts=[dict(result="failed", step=2, log="UNPUBLISHED"), dict(result="passed")])
        row = next(a for a in self.report["apps"] if a["name"] == "jitsi")
        row["journeys"] = [task]
        with patch.object(c.subprocess, "check_output", return_value=raw) as show:
            result = self.normalize()
            self.assertIn(self.seed["apksim"] + ":scripts/journeys/jitsi/room.json", show.call_args.args[0])
            self.assertNotIn("UNPUBLISHED", json.dumps(result))
            html = c.render(result, None, [result], "./")
            self.assertIn('data-journey="mixed"', html)
            self.assertIn("Failed at step 2 / Passed", html)
            self.assertIn("0 of 1 journey passed twice", html)
            for fields in [dict(id="../secret"), dict(revision="0"*64), dict(attempts=[]),
                           dict(attempts=[dict(result="failed", step=5)]*2),
                           dict(attempts=[dict(result="skipped")]*2)]:
                with self.subTest(fields=fields), patch.dict(task, fields), self.assertRaises(ValueError):
                    self.normalize()
            row["journeys"].append(task)
            with self.assertRaises(ValueError):
                self.normalize()

    def test_one_step_blocked_journey(self):
        row = self.seed["apps"][0]
        row["journeys"] = [dict(id="resume", title="Resume", steps=1, attempts=[dict(result="blocked")]*2)]
        html = c.render(self.seed, None, [self.seed], "./")
        self.assertIn("1 app with journey attempts · 0 of 1 journey passed twice", html)
        self.assertIn("1 step · Blocked / Blocked", html)

    def test_journey_specs(self):
        apps = json.loads((c.ROOT / "scripts/corpus.json").read_text())["apps"]
        tasks = c.journeys.catalog({a["name"] for a in apps})
        self.assertIn(("opencalculator", "multiply"), tasks)
        raw = (c.journeys.SPECS / "jitsi/room.json").read_bytes()
        spec = json.loads(raw)
        for bad in [dict(do="command", command=["quit"]), dict(at=[2, 3]), dict(n=True),
                    dict(target={"text": "Settings", "id": "x"}), dict(target={"text": "x\ny"})]:
            with patch.dict(spec["steps"][0], bad), self.assertRaises(ValueError):
                c.journeys.validate(json.dumps(spec).encode())
        del spec["steps"][-1]["expect"]
        with self.assertRaises(ValueError):
            c.journeys.validate(json.dumps(spec).encode())

    def test_accessibility_and_lifecycle_specs(self):
        def validate(target, expectation):
            step = dict(n=1, do="tap", target=target, expect=[expectation])
            raw = json.dumps(dict(format="apksim-journey/1", title="Example", steps=[step])).encode()
            c.journeys.validate(raw)

        validate({"desc": "Send\nTab 2 of 3"}, {"desc": "File"})
        validate({"text": "Home\u00a0Assistant"}, {"view": "org.example.GameView"})
        for value in [{}, {"text": "unexpected"}, {"command": "quit"}, {"view": ".*"},
                      {"desc": ""}, {"desc": "File", "view": "other"}, {"desc": 7}]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                validate({"text": "tab"}, value)

    def test_visible_description(self):
        def control(command):
            self.assertEqual(command, "nodes")
            return '[1,2,3,4] offscreen desc="Hidden" ; [1,2,3,4] text="Label" desc="Send\\nTab 2" ;'

        self.assertIsNone(journey.expect(control, {"desc": "Send\nTab 2"}, 0))
        self.assertIsNone(journey.expect(control, "Label", 0))
        self.assertIsNotNone(journey.expect(control, {"desc": "Label"}, 0))
        self.assertIsNotNone(journey.expect(control, {"desc": "Hidden"}, 0))
        self.assertIsNotNone(journey.expect(control, {}, 0))
        self.assertIsNotNone(journey.expect(control, {"id": "Label"}, 0))

    def test_resume_requires_stop_redraw_and_same_activity(self):
        def run(stopped="Game=stopped", resumed="Game=resumed", frames=2):
            replies = iter([("stack", "Game=resumed"), ("home", "ok"), ("stack", stopped),
                            ("stats", "frames=1"), ("resume", "ok"), ("stack", resumed),
                            ("stats", f"frames={frames}")])

            def control(command):
                expected, result = next(replies)
                self.assertEqual(command, expected)
                return result

            return journey.home_resume(control, 0)

        self.assertIsNone(run())
        self.assertIsNotNone(run(stopped="Game=paused"))
        self.assertIsNotNone(run(resumed="Error=resumed"))
        self.assertIsNotNone(run(frames=1))

    def test_render_view_requires_visible_bounds_and_accessible_window(self):
        view = {"type": "view", "class": "GameView", "bounds": [1, 2, 10, 20]}
        window = {"type": "window", "accessible": True, "bounds": [0, 0, 100, 100], "children": [view]}
        tree = {"display": {"width": 100, "height": 100}, "windows": [window]}
        self.assertTrue(journey.visible_view(tree, "GameView"))
        self.assertFalse(journey.visible_view(tree, "View"))
        for node, invalid in [(window, dict(accessible=False)), (window, dict(visibility="gone")),
                              (view, dict(bounds=[100, 0, 110, 20])), (view, dict(alpha=0)),
                              (window, dict(bounds=[15, 15, 25, 25])), (window, dict(alpha=0)),
                              (view, dict(bounds=[5, 5, 5, 5]))]:
            with patch.dict(node, invalid):
                self.assertFalse(journey.visible_view(tree, "GameView"))

    def test_bad_view_reply_fails_the_step(self):
        view = {"type": "view", "bounds": [0, 0, 10, 10]}
        tree = {"display": {"width": 100, "height": 100},
                "windows": [{"accessible": True, "type": "window", "bounds": [0, 0, 100, 100], "children": [view]}]}
        for reply in ["error: unavailable", "null", "{}", '{"display":null}', json.dumps(tree)]:
            with self.subTest(reply=reply):
                why = journey.expect(lambda _: reply, {"view": "GameView"}, 0)
                self.assertIn("expected visible view", why)
        view["class"] = "GameView"
        replies = iter(["error: unavailable", json.dumps(tree)])
        with patch.object(journey.time, "sleep"):
            self.assertIsNone(journey.expect(lambda _: next(replies), {"view": "GameView"}, 5))

    def test_junit(self):
        def suite(failed):
            return (f'<testsuite tests="2" failures="{int(failed)}" skipped="{int(failed)}">'
                    '<testcase name="01 tap">' + ('<failure/>' if failed else '') + '</testcase>'
                    '<testcase name="02 back">' + ('<skipped/>' if failed else '') + '</testcase></testsuite>').encode()
        check = c.journeys.classify
        self.assertEqual(check(0, suite(False), 2), dict(result="passed"))
        self.assertEqual(check(1, suite(True), 2), dict(result="failed", step=1))
        for code, xml in [(1, b""), (2, suite(False)), (0, b"broken"), (1, suite(False)),
                          (1, suite(True).replace(b"<skipped/>", b"")), (0, suite(True)),
                          (0, suite(False).replace(b"02 back", b"01 back")), (0, b"x"*65537)]:
            self.assertEqual(check(code, xml, 2), dict(result="blocked"))

    @patch("sys.stdout", new_callable=io.StringIO)
    def test_attempt_timeout_and_cleanup_timeout(self, output):
        with patch.object(c.journeys.subprocess, "run", side_effect=subprocess.TimeoutExpired("docker", 100)) as run:
            result = c.journeys.attempt("image", "app.apk", "task.json", 3)
            self.assertEqual(result, dict(result="blocked"))
            launch, cleanup = [call.args[0] for call in run.call_args_list]
            self.assertEqual(cleanup, ["docker", "rm", "-f", launch[launch.index("--name") + 1]])
            self.assertIn("cleanup timed out", output.getvalue())

    def test_completed_pair_survives_later_interruption(self):
        app = next(a for a in self.apps if a["name"] == "jitsi")
        tasks = c.journeys.catalog({a["name"] for a in json.loads((c.ROOT / "scripts/corpus.json").read_text())["apps"]})
        spec = tasks["jitsi", "room"]
        with tempfile.TemporaryDirectory() as d, patch.object(c.journeys.corpus, "fetch", return_value=("app.apk", None)), \
                patch.object(c.journeys, "catalog", return_value={("jitsi", "room"): spec, ("jitsi", "next"): spec}), \
                patch.object(c.journeys, "attempt") as attempt, patch("sys.stdout", new_callable=io.StringIO):
            path = Path(d) / "launch.json"
            path.write_text(json.dumps(dict(host="linux-arm64", apps=[app])))
            with patch("sys.argv", ["corpus_journeys.py", "--only", "jitsi", "--report", str(path)]):
                attempt.side_effect = [dict(result="passed")] * 3 + [OSError("interrupted")]
                with self.assertRaises(OSError):
                    c.journeys.main()
                row = json.loads(path.read_text())["apps"][0]
                self.assertEqual([t["id"] for t in row["journeys"]], ["room"])
                self.assertEqual(c.journey_state(row["journeys"][0]), "passed")

    def test_attach_only_after_collection(self):
        app = next(a for a in self.apps if a["name"] == "jitsi")
        original = json.dumps(dict(host="linux-arm64", apps=[app]))
        with tempfile.TemporaryDirectory() as d, patch.object(c.journeys.corpus, "fetch", return_value=("app.apk", None)), \
                patch.object(c.journeys, "attempt") as attempt, patch("sys.stdout", new_callable=io.StringIO):
            path = Path(d) / "launch.json"
            path.write_text(original)
            with patch("sys.argv", ["corpus_journeys.py", "--only", "jitsi", "--report", str(path)]):
                attempt.side_effect = [dict(result="passed"), OSError("interrupted")]
                with self.assertRaises(OSError):
                    c.journeys.main()
                self.assertEqual(path.read_text(), original)
                attempt.side_effect = [dict(result="blocked"), dict(result="passed")]
                c.journeys.main()
                row = json.loads(path.read_text())["apps"][0]
                self.assertEqual(c.journey_state(row["journeys"][0]), "mixed")
                self.assertEqual(row["result"], app["result"])

    def test_history_limit_and_changed_build(self):
        runs = c.history([dict(self.seed, run=i, generated=f"2027-02-{i:02}T00:00:00Z") for i in range(1, 13)])
        self.assertEqual([r["run"] for r in runs], list(range(12, 4, -1)))
        changed = dict(self.apps[0], sha256="0"*64, result="fail", firstFrameMs=None)
        self.assertNotIn("Previously", c.row(changed, self.seed, self.apps[0]))

    def test_history_and_page(self):
        newer = dict(self.normalize(), run=10, attempt=2, generated="2027-01-04T00:00:00Z")
        newer["apps"][0]["rerun"] = "fail"
        newer["apps"][1]["stack"] = "<b>example</b>"
        runs = c.history([newer, self.seed, dict(newer, attempt=1)])
        self.assertEqual(runs, [newer, self.seed])
        with tempfile.TemporaryDirectory() as d:
            out = Path(d)
            c.build(out, runs)
            page = (out / "index.html").read_text()
            self.assertIn('data-state="mixed"', page)
            self.assertIn('Latest run', page)
            self.assertIn('Previously launched', page)
            self.assertIn('rel="canonical" href="https://apksim.dev/compatibility/"', page)
            self.assertIn('&lt;b&gt;example&lt;/b&gt;', page)
            self.assertNotIn('@@', page)
            catalog = json.loads((c.ROOT / "scripts/corpus.json").read_text())["apps"]
            self.assertEqual(page.count('<details id='), len(catalog))
            self.assertIn('id="opencalculator" data-state="pending"', page)
            self.assertEqual(json.loads((out / "results.json").read_text())["runs"], runs)
            archived = (out / "runs" / str(self.seed["run"]) / "index.html").read_text()
            self.assertIn('../../style.css', archived)
            self.assertIn('Archived run', archived)
            self.assertNotIn('data-state="pending"', archived)
            self.assertIn(f'rel="canonical" href="https://apksim.dev/compatibility/runs/{self.seed["run"]}/"', archived)
            self.assertNotIn('Previously launched', archived)


if __name__ == "__main__":
    unittest.main()
