#!/usr/bin/env python3
"""Check rollback-bench.py without an APK, simulator, network or idle waits."""
import importlib.util
import io
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("bench", Path(__file__).with_name("rollback-bench.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


class FakeServer:
    """A restored calculator keeps its text, but the next digit goes at the start."""
    def __init__(self, app):
        self.editor = app == bench.CALC
        self.instance = None
        self.sessions = []
        self.checkpoints = {}

    def start(self, mode, text):
        assert self.instance is None
        self.sessions.append([mode])
        self.instance = SimpleNamespace(id=f"a{len(self.sessions)}", cmd=lambda _: "heapUsedMb=18 footprintMb=-1")
        self.text = text
        self.at_start = self.editor and mode == "restore"
        return "launched " + self.instance.id

    def get(self, args):
        assert self.instance.id == args["instance"]
        return self.instance

    def t_launch(self, args):
        assert args["apk"] == "fixture.apk" and "--clock" in args["options"]
        return self.start("fresh", "" if self.editor else "Main View")

    def t_checkpoint(self, args):
        self.get(args)
        bundle = io.BytesIO()
        with zipfile.ZipFile(bundle, "w") as z:
            z.writestr("manifest.json", '{"checkpoint":{"notes":[]}}')
        self.checkpoints["c7"] = (self.text, None, None, bundle.getvalue())
        return "checkpoint c7"

    def t_restore(self, args):
        return self.start("restore", self.checkpoints[args["checkpoint"]][0])

    def t_quit(self, args):
        self.get(args)
        self.instance = None

    def t_drop_checkpoint(self, args):
        del self.checkpoints[args["checkpoint"]]

    def nodes(self, i):
        assert i is self.instance
        return [dict(text=self.text, field=self.editor)]

    def capture_png(self, i):
        return self.text.encode()

    def action(self, name, args):
        self.get(args)
        key = args.get("text") or args.get("key") or args.get("selector") or name
        self.sessions[-1].append(key)
        if not self.editor:
            if name == "swipe":
                assert args["x1"] < args["x2"] and self.text == "To-Do"
                self.text = "Share -> Markor"
            elif key == "DONE":
                assert self.text == "QuickNote"
                self.text = bench.STORAGE
            else:
                assert key == "desc=NEXT"
                self.text = {"Main View": "View", "View": "Share -> Markor",
                             "Share -> Markor": "To-Do", "To-Do": "QuickNote"}[self.text]
        elif key == "MOVE_END":
            self.at_start = False
        elif key == "=":
            self.text = {"7×6": "42", "7×8": "56"}.get(self.text, "Error")
        else:
            self.text = key + self.text if self.at_start else self.text + key


class RollbackCheck(unittest.TestCase):
    def trial(self, app, n=1):
        server = FakeServer(app)
        with tempfile.TemporaryDirectory() as tmp, patch.object(bench.time, "sleep"), redirect_stdout(io.StringIO()):
            result = bench.trial(server, "fixture.apk", app, Path(tmp), n)
        self.assertIsNone(server.instance)
        self.assertFalse(server.checkpoints)
        return result, server.sessions

    def test_offline_launch_and_replay(self):
        server = bench.Offline.__new__(bench.Offline)
        with patch.object(bench.mcp.Server, "start") as start:
            with self.assertRaises(ValueError):
                server.start(["apksim", "app.apk"])
            start.assert_not_called()
            server.start(["apksim", "--headless", "app.apk"])
            self.assertEqual(start.call_args.args[0], ["apksim", "--no-network", "--headless", "app.apk"])
            replay = ["apksim", "replay", "--no-network", "--headless", "test.apkrec"]
            server.start(replay.copy())
            self.assertEqual(start.call_args.args[0], replay)

    def test_exact_editor(self):
        nodes = [dict(text="42", field=False), dict(text="142", field=True)]
        self.assertFalse(bench.visible(nodes, "42", True))
        self.assertTrue(bench.visible(nodes, "42", False))
        self.assertTrue(bench.visible(nodes, "142", True))

    def test_restored_cursor(self):
        trial, sessions = self.trial(bench.CALC)
        for digit in ("6", "8"):
            self.assertIn(["fresh", "7", "×", digit, "=", "+"], sessions)
            self.assertIn(["restore", digit, "=", "+"], sessions)
            self.assertIn(["restore", "MOVE_END", digit, "=", "+"], sessions)
        for row in trial["rows"]:
            self.assertTrue(row["prefix"]["matched"])
            self.assertEqual(bench.passed(row), row["mode"] != "restore")
            if row["mode"] == "restore":
                self.assertTrue(row["steps"][0]["wrong_matched"])
        report = dict(tasks={bench.CALC: dict(trials=[trial])})
        bench.finish(report)
        self.assertTrue(report["complete"])
        self.assertFalse(report["matched"])
        summary = report["tasks"][bench.CALC]["summary"]
        self.assertEqual(summary["restore"]["passed"], 0)
        self.assertEqual(summary["move-end"]["same_png_series"], 2)
        self.assertIsNone(summary["fresh"]["median_footprint_mib"])

    def test_both_directions_and_pixel_only_difference(self):
        trial, sessions = self.trial("markor", 2)
        self.assertEqual(trial["captured_branch"], "back")
        self.assertIn(["restore", "swipe"], sessions)
        self.assertIn(["restore", "desc=NEXT", "DONE"], sessions)
        self.assertTrue(all(bench.passed(r) for r in trial["rows"]))
        row = next(r for r in trial["rows"] if r["mode"] == "restore")
        row["steps"][-1]["png_sha256"] = "0" * 64
        report = dict(tasks={"markor": dict(trials=[trial])})
        bench.finish(report)
        self.assertTrue(report["matched"])
        restored = report["tasks"]["markor"]["summary"]["restore"]
        self.assertEqual((restored["attempts"], restored["passed"], restored["same_png_series"]), (2, 2, 1))

    def test_capture_alone_can_diverge(self):
        trial, _ = self.trial("markor")
        trial["after"]["matched"] = False
        report = dict(tasks={"markor": dict(trials=[trial])})
        bench.finish(report)
        self.assertEqual(report["tasks"]["markor"]["captured_passed"], 0)
        self.assertFalse(report["matched"])

    def test_incomplete_or_ambiguous_evidence(self):
        for editor, branch in [(True, "forward"), (False, "6"), (False, "unknown")]:
            with self.assertRaisesRegex(ValueError, "unknown continuation"):
                bench.continuation(None, None, editor, branch, None, "bad")
        good = dict(matched=True, wrong_matched=False)
        bad = dict(matched=True, wrong_matched=True)
        for branch, pre, steps in [("back", good, []), ("forward", good, [good]), ("other", good, [good]),
                                   ("back", bad, [good]), ("back", good, [bad])]:
            self.assertFalse(bench.passed(dict(branch=branch, prefix=pre, steps=steps)))
        trial, _ = self.trial("markor")
        fresh = next(r for r in trial["rows"] if r["mode"] == "fresh")
        fresh["steps"][-1]["matched"] = False
        with self.assertRaisesRegex(ValueError, "uninterrupted control failed"):
            bench.summary([trial])


if __name__ == "__main__":
    unittest.main()
