#!/usr/bin/env python3
"""Check MCP state against a changing screen without a JVM or APK."""
import base64, io, json, os, tempfile, unittest, zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import mcp

PNG = (Path(mcp.ROOT) / "testapks/flutter-fixture/assets/quad.png").read_bytes()
WAIT = "settle 500 32 50 tree 100"


class StateCheck(unittest.TestCase):
    @staticmethod
    def tree(*records):
        """`ui-tree mcp`: the activity, the screen's size and one record a node (its flags: v visible, c clickable, e editable)."""
        return json.dumps(["test.Main", 100, 100, [[0, role, "", flags, bounds, text, "", "", uid]
                                                   for uid, (role, flags, bounds, text) in enumerate(records)]])

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / "results"
        state = patch.object(mcp, "STATE", str(self.root / "Application Support"))
        state.start()
        self.addCleanup(state.stop)
        args = SimpleNamespace(apps=[], out=str(self.out), max=2, window=False, apksim=None)
        self.server = mcp.Server(args)
        self.addCleanup(os.close, self.server.outdir.fd)
        self.addCleanup(os.close, self.server.scratchdir.fd)
        self.addCleanup(self.server.shutdown)
        self.server.inst = {}
        self.instance = SimpleNamespace(id="a1", engine="apksim", tree=mcp.Tree(), cmd=self.reply, alive=lambda: True,
                                        close=lambda: None)
        self.server.inst["a1"] = self.instance
        self.commands = []
        self.replies = {
            WAIT: "settled in 34 ms", "ui rev": '{"rev":7}',
            "ui-tree mcp": self.tree(("Button", "vc", [0, 0, 20, 30], "Add"), ("TextView", "", [0, 30, 20, 60], "Hidden")),
            "shot": "ok",
        }

    def reply(self, cmd):
        self.commands.append(cmd)
        if cmd.startswith("shot "):
            self.shot = Path(cmd.split()[1])
            self.assertEqual(str(self.shot), cmd[5:])
            self.assertEqual(self.shot.parent.stat().st_mode & 0o077, 0)
            self.assertNotIn(" ", cmd[5:])  # though the state folder has one, as on an installed Mac
            if self.replies["shot"] == "link":
                self.shot.symlink_to(self.root / "private")
                return "ok"
            self.shot.write_bytes(PNG)
            self.replies["ui rev"] = '{"rev":8}'
            return self.replies["shot"]
        if cmd == "tap 10 15":
            self.replies["ui-tree mcp"] = self.replies["ui-tree mcp"].replace("Add", "Done")
            return "ok"
        return self.replies[cmd]  # any unexpected commands fail

    def test_checkpoint_bundle(self):
        buf = io.BytesIO()
        digest = "a" * 64
        manifest = dict(format="apksim-flight-recording/1", apkSha256=digest, package="example.app",
                        checkpoint=dict(id=3, device=dict(launcher="ignored")), extra="ignored")
        with zipfile.ZipFile(buf, "w") as z:
            z.writestr("manifest.json", json.dumps(manifest))
            z.writestr("checkpoint/state.bin", b"state")
            z.writestr("checkpoint/data.zip", b"data")
            z.writestr("input.jsonl", b"input")
            z.writestr("network.har", b"responses")
        seen, clean = mcp.checkpoint_bundle(buf.getvalue(), 3)
        self.assertEqual(seen, digest)
        with zipfile.ZipFile(io.BytesIO(clean)) as z:
            self.assertEqual(set(z.namelist()), {"manifest.json", "checkpoint/state.bin",
                                                "checkpoint/data.zip", "network.har"})
            self.assertEqual(json.loads(z.read("network.har"))["log"]["entries"], [])
            kept = json.loads(z.read("manifest.json"))
            self.assertNotIn("extra", kept)
            self.assertEqual(kept["checkpoint"]["device"], {})
            self.assertEqual(z.read("checkpoint/state.bin"), b"state")
            self.assertEqual(z.read("checkpoint/data.zip"), b"data")
        with self.assertRaisesRegex(mcp.Fail, "unexpected checkpoint"):
            mcp.checkpoint_bundle(buf.getvalue(), 4)
        with patch.object(mcp, "CHECKPOINT_BYTES", 10), self.assertRaisesRegex(mcp.Fail, "exceeds"):
            mcp.checkpoint_bundle(buf.getvalue(), 3)

    def test_restore_rechecks_apk(self):
        apk = self.root.resolve() / "changed.apk"
        apk.write_bytes(b"changed")
        self.server.apps = [str(apk.parent)]
        self.server.checkpoints["c1"] = ("a1", str(apk), "a" * 64, b"", ())
        with self.assertRaisesRegex(mcp.Fail, "unchanged APK"):
            self.server.t_restore({"checkpoint": "c1"})
        self.server.apps = []
        with self.assertRaisesRegex(mcp.Fail, "allowed folders"):
            self.server.t_restore({"checkpoint": "c1"})

    def test_restore_keeps_launch_settings_but_not_seeds(self):
        apk = self.root.resolve() / "app.apk"
        apk.write_bytes(b"first build")
        self.server.apps = [str(apk.parent)]
        opts = ["--permissions", "grant", "--camera", "fake", "--soft-keyboard"]
        with patch.object(self.server, "start") as start:
            self.server.t_launch({"apk": str(apk), "options": opts + ["--locale", "fr-FR",
                                 "--data-file", "files/example=text:original"]})
            _, _, digest, saved = start.call_args.args
            self.assertEqual(list(saved), opts)
            self.assertEqual(digest, mcp.apk_digest(apk))
            self.server.checkpoints["c1"] = ("a1", str(apk), digest, b"bundle", saved)
            self.server.t_restore({"checkpoint": "c1"})
            cmd, _, _, inherited = start.call_args.args
            self.assertEqual(saved, inherited)
            self.assertEqual(cmd[-len(opts)-1:-1], opts)
            self.assertFalse(Path(cmd[cmd.index("--out") + 1]).exists())
            self.assertFalse(Path(cmd[-1]).exists())

    def test_text_and_refs(self):
        tool = next(t for t in mcp.tool_list() if t["name"] == "state")
        self.assertTrue(tool["annotations"]["readOnlyHint"])
        self.assertNotIn("save", tool["inputSchema"]["properties"])
        text, = self.server.t_state({})
        self.assertEqual(text["text"], 'a1 | Main | settled in 34 ms | UI rev 7 | 1 node\ne1 "Add" click')
        self.assertEqual(self.commands, [WAIT, "ui rev", "ui-tree mcp", "ui rev"])
        self.replies["settle 2500 150"] = "settled"
        self.assertIn('~ e1 "Add" -> "Done"', self.server.t_tap({"ref": "e1"}))
        self.assertIn('e1 "Done" click', self.server.t_state({})[0]["text"])

    def test_image_and_events(self):
        self.replies[WAIT] = "error: not settled after 101 ms (tree stable): a frame is wanted"
        self.replies["events 1"] = json.dumps({"next": 10, "missed": 2, "events": [{"seq": n} for n in range(4, 11)]})
        text, image = self.server.t_state({"instance": "a1", "bounds": True, "screenshot": True, "since": 1})
        self.assertIn("not settled after 101 ms", text["text"])
        self.assertIn("changed during capture", text["text"])
        self.assertIn('e1 "Add" click @0,0,20,30', text["text"])
        self.assertEqual(self.commands, [WAIT, "ui rev", "ui-tree mcp", "shot " + str(self.shot), "ui rev", "events 1"])
        self.assertEqual(json.loads(text["text"].split("\nevents ")[1]),
                         {"next": 10, "missed": 2, "omitted": 2, "events": [{"seq": n} for n in range(6, 11)]})
        self.assertEqual(image["mimeType"], "image/png")
        self.assertEqual(base64.b64decode(image["data"]), PNG)
        self.assertFalse(os.path.lexists(self.shot))
        self.assertEqual(list(self.out.iterdir()), [])

    def test_busy_and_limited(self):
        self.replies[WAIT] = "error: write lease held by another client (claim --force to take over)"
        self.replies["events 0"] = "error: event feed off (events on to start)"
        self.replies["ui-tree mcp"] = self.tree(("Button", "vc", [0, 0, 20, 30], "Add"), ("EditText", "ve", [0, 0, 9, 9], ""),
                                                *[("TextView", "v", [20, 20, 29, 29], "x" * 500)] * 30)
        text = self.server.t_state({"since": 0})[0]["text"]
        for part in ("settle skipped", "event feed off", "e2 field", "2 more: call nodes", "x" * 160 + "…"):
            self.assertIn(part, text)
        self.assertNotIn("x" * 161, text)
        self.assertNotIn("claim --force", text)
        self.assertEqual(len(self.instance.tree.nodes), 32)

    def test_nodes_includes_the_unnamed_field_past_the_state_limit(self):
        self.replies["ui-tree mcp"] = self.tree(*[("TextView", "v", [20, 20, 29, 29], "one")] * 30, ("EditText", "ve", [1, 2, 9, 9], ""))
        self.replies["settle 2500 150"] = "settled"
        self.assertIn("1 more: call nodes", self.server.t_state({})[0]["text"])
        self.assertIn("e31 field @1,2,9,9", self.server.t_nodes({"bounds": True}))

    def test_refusals(self):
        for args in ({"save": True}, {"screenshot": "file"}, {"bounds": 1}, {"since": -1}, {"since": True},
                     {"since": 2**63}, {"since": "on"}, {"instance": []}, {"instance": "wrong"}):
            with self.assertRaises(mcp.Fail):
                self.server.t_state(args)
        self.assertEqual(self.commands, [])
        self.replies["ui rev"] = '{"rev":null}'
        with self.assertRaisesRegex(mcp.Fail, "ui rev"):
            self.server.t_state({})

    def test_failed_shot_discards_partial_data(self):
        (self.root / "private").write_bytes(b"private")
        for reply in ("error: cannot write", "link"):
            self.replies["shot"] = reply
            with self.assertRaisesRegex(mcp.Fail, "shot"):
                self.server.t_state({"screenshot": True})
            self.assertFalse(os.path.lexists(self.shot))
            self.assertEqual(self.instance.tree.nodes, [])
        self.assertEqual((self.root / "private").read_bytes(), b"private")

    def test_standalone_screenshot_still_saves_the_original(self):
        self.replies["settle 2500 150"] = "settled"
        image, text = self.server.t_screenshot({"max_size": 32, "save": True})
        self.assertFalse(os.path.lexists(self.shot))
        self.assertEqual(base64.b64decode(image["data"]), mcp.png_scale(PNG, 32))
        saved, = self.out.iterdir()
        self.assertEqual(saved.read_bytes(), PNG)
        self.assertEqual(text["text"], "saved " + str(saved.resolve()))

    def test_the_scratch_folder(self):
        self.server.shutdown()
        self.assertFalse(os.path.exists(self.server.scratch))
        # ART takes a path with spaces, and its sandbox allows this folder. It has no `ui rev`, so no state either.
        art = mcp.Server(SimpleNamespace(apps=[], out=str(self.out), max=2, window=False, apksim=None, engine="art"))
        self.addCleanup(os.close, art.outdir.fd)
        self.addCleanup(os.close, art.scratchdir.fd)
        self.assertEqual(os.path.dirname(art.scratch), os.path.join(mcp.STATE, "mcp-tmp"))
        self.assertNotIn("state", [t[0] for t in art.tools])
        art.shutdown()


if __name__ == "__main__":
    unittest.main()
