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
        self.instance = SimpleNamespace(id="a1", engine="apksim", ios=False, flat_nodes=False, apk="app.apk",
                                        size=(100, 100), tree=mcp.Tree(), cmd=self.reply, alive=lambda: True,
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
        names = [t[0] for t in art.tools]
        self.assertNotIn("state", names)
        for branch_tool in ("checkpoint", "checkpoints", "restore", "drop_checkpoint"):
            self.assertIn(branch_tool, names)
        art.shutdown()

    def test_flat_editor_rejects_clear_before_tapping(self):
        self.instance.flat_nodes = True
        with self.assertRaisesRegex(mcp.Fail, "editor replacement"):
            self.server.t_type({"tap_text": "Add", "clear": True, "text": "new"})
        self.assertEqual(self.commands, [])

    def test_ios_flat_nodes_selector_and_button_dedup(self):
        raw = ('[10,20,110,60] clickable text="Submit" id="submit_btn" role="Button" ; '
               '[20,30,100,50] text="Submit" role="StaticText" ; '
               '[10,80,210,120] field hint="Email" id="email_field" ; '
               '[10,140,110,180] disabled text="Locked" id="locked_btn"')
        nodes = mcp.parse_nodes(raw)
        self.assertEqual(len(nodes), 3)
        self.assertEqual([n["id"] for n in nodes], ["submit_btn", "email_field", "locked_btn"])
        self.assertEqual(len(mcp.match_flat_selector(nodes, "resId=submit_btn clickable=true")), 1)
        self.assertEqual(len(mcp.match_flat_selector(nodes, "testTag=email_field field=true")), 1)
        self.assertEqual(len(mcp.match_flat_selector(nodes, "enabled=false textContains=lock")), 1)
        self.assertEqual(len(mcp.match_flat_selector(nodes, "role=button text=Submit")), 1)

    def test_ios_state_type_device_and_unsupported_commands(self):
        self.instance.ios = True
        self.instance.flat_nodes = True
        self.instance.apk = "Demo.ipa"
        self.replies["activity"] = "DemoViewController"
        self.replies["nodes"] = '[10,20,110,60] clickable text="Tap Me" id="tap_me" ; [10,80,210,120] field hint="Note" id="note_field"'
        self.replies["events 0"] = "unknown command: events"
        self.replies["settle 2500 150"] = "settled"
        self.replies["type Hello"] = "ok"
        self.replies["key SPACE"] = "ok"
        self.replies["type world"] = "ok"
        self.replies["key ENTER"] = "ok"
        self.replies["type line2"] = "ok"
        self.replies["biometrics match"] = "ok"
        self.replies["device iphone-16"] = "ok"
        self.replies["ui tree"] = "unknown command: ui"
        self.replies["rec"] = "unknown command: rec"

        text, = self.server.t_state({"since": 0})
        self.assertIn("a1 | DemoViewController | settled in 34 ms | iOS | 2 nodes", text["text"])
        self.assertIn("event feed unavailable", text["text"])

        sel_nodes = self.server.t_nodes({"selector": "resId=tap_me clickable=true", "bounds": True})
        self.assertIn('e1 "Tap Me" #tap_me click @10,20,110,60', sel_nodes)

        typed = self.server.t_type({"text": "Hello world\nline2"})
        self.assertIn("typed 17 chars ok", typed)
        self.assertIn("type Hello", self.commands)
        self.assertIn("key SPACE", self.commands)
        self.assertIn("key ENTER", self.commands)
        self.assertIn("type line2", self.commands)

        self.assertIn("biometrics match:", self.server.t_device({"setting": "biometrics", "value": "match"}))
        self.assertIn("device iphone-16:", self.server.t_device({"setting": "device", "value": "iphone-16"}))

        with self.assertRaisesRegex(mcp.Fail, "checkpoint is not supported on iOS"):
            self.server.t_checkpoint({})
        with self.assertRaisesRegex(mcp.Fail, "not supported"):
            self.server.t_inspect({"action": "tree"})
        with self.assertRaisesRegex(mcp.Fail, "not supported"):
            self.server.t_record({"action": "status"})
        before_cmds = len(self.commands)
        with self.assertRaisesRegex(mcp.Fail, "until is not supported on iOS"):
            self.server.action("tap", {"ref": "e1", "until": "text=Done"})
        self.assertEqual(len(self.commands), before_cmds)

    def test_ui_tree_error_raises_without_switching_to_flat_nodes(self):
        self.replies["ui-tree mcp visible=true bad=1"] = "error: unknown selector key bad"
        with self.assertRaisesRegex(mcp.Fail, "ui-tree: error: unknown selector key bad"):
            self.server.nodes(self.instance, "bad=1")
        self.assertFalse(self.instance.flat_nodes)
        # Subsequent normal calls continue using ui-tree mcp.
        nodes = self.server.nodes(self.instance)
        self.assertEqual(len(nodes), 1)
        self.assertFalse(self.instance.flat_nodes)

    def test_legacy_fallback_without_ui_tree_or_type64(self):
        self.replies["ui-tree mcp"] = "unknown command: ui-tree"
        self.replies["ui rev"] = "unknown command: ui"
        self.replies["config"] = "unknown command: config"
        self.replies["display"] = "390x844 @3x"
        self.replies["activity"] = "unknown command: activity"
        self.replies["nodes"] = '[0,0,100,40] clickable text="Go"'
        self.replies["settle 2500 150"] = "settled"
        self.replies["type64 aGk="] = "unknown command: type64"
        self.replies["type hi"] = "ok"

        text, = self.server.t_state({})
        self.assertTrue(self.instance.flat_nodes)
        self.assertEqual(self.instance.size, (390, 844))
        self.assertIn("no UI rev", text["text"])
        self.assertIn('e1 "Go" click', text["text"])
        self.assertIn("typed 2 chars ok", self.server.t_type({"text": "hi"}))

    def test_ios_launch_command_and_udid_fresh_default(self):
        apps = self.root / "apps"
        apps.mkdir()
        app_bundle = apps / "Demo.app"
        app_bundle.mkdir()
        ipa = apps / "Demo.ipa"
        ipa.write_bytes(b"PK\x03\x04")
        fake_ipasim = self.root / "ipasim"
        fake_ipasim.write_text("#!/bin/sh\nexit 0\n")
        fake_ipasim.chmod(0o755)
        self.server.apps = [str(apps.resolve())]
        self.server.ipasim = str(fake_ipasim)
        self.server.inst = {}
        seen = []

        def fake_start(cmd, apk, digest, options, window=False, restored=None, env_extra=None):
            seen.append((cmd, apk, digest, env_extra))
            return "launched"

        with patch.object(self.server, "start", side_effect=fake_start):
            self.server.t_launch({"apk": str(app_bundle), "options": ["--ios-backend", "coresim", "--ios-profile", "diet", "--location", "-33.87,151.21"]})
            self.server.t_launch({"apk": str(ipa), "options": ["--ios-udid", "11111111-2222-3333-4444-555555555555"]})
            self.server.t_launch({"apk": str(ipa), "fresh": True, "options": ["--ios-udid", "11111111-2222-3333-4444-555555555555"]})

        self.assertEqual(seen[0][0][:4], [str(fake_ipasim), "--control", "auto", "--headless"])
        self.assertIn("--fresh", seen[0][0])
        self.assertIn("--location=-33.87,151.21", seen[0][0])
        self.assertEqual(seen[0][3], {"APKSIM_HOME": os.path.join(mcp.STATE, "mcp-ios")})
        self.assertNotIn("--fresh", seen[1][0])
        self.assertIn("--fresh", seen[2][0])
        self.assertIsNone(seen[0][2])

        # Passing --apksim (as the `apksim mcp` launcher does) must not replace ipasim/ipasim.
        with patch.object(mcp, "find_ios_launcher", return_value=str(fake_ipasim)):
            srv = mcp.Server(SimpleNamespace(apps=[], out=str(self.out), max=1, window=False, apksim="/usr/local/bin/apksim"))
            self.addCleanup(os.close, srv.outdir.fd)
            self.addCleanup(os.close, srv.scratchdir.fd)
            self.addCleanup(srv.shutdown)
            self.assertEqual(srv.apksim, "/usr/local/bin/apksim")
            self.assertEqual(srv.ipasim, str(fake_ipasim))

        with self.assertRaisesRegex(mcp.Fail, "flight recording"):
            self.server.t_launch({"apk": str(ipa), "record": True})
        with self.assertRaisesRegex(mcp.Fail, "--ios-backend"):
            self.server.t_launch({"apk": str(ipa), "options": ["--ios-backend", "bogus"]})
        with self.assertRaisesRegex(mcp.Fail, "not allowed"):
            self.server.t_launch({"apk": str(ipa), "options": ["--activity", "Main"]})

    def test_art_checkpoint_bundle_and_restore(self):
        buf = io.BytesIO()
        digest = "b" * 64
        art_state = b"ARTC\x00\x00\x00\x01payload"
        manifest = dict(format="apksim-flight-recording/1", apkSha256=digest, package="example.art",
                        checkpoint=dict(id=2, artStateVersion=1, device=dict(width=822)), extra="ignored")
        with zipfile.ZipFile(buf, "w") as z:
            z.writestr("manifest.json", json.dumps(manifest))
            z.writestr("checkpoint/art-state.bin", art_state)
            z.writestr("checkpoint/state.bin", b"legacy")
            z.writestr("checkpoint/data.zip", b"legacy-zip")
            z.writestr("input.jsonl", b"input")
        seen, clean = mcp.checkpoint_bundle(buf.getvalue(), 2, engine="art")
        self.assertEqual(seen, digest)
        with zipfile.ZipFile(io.BytesIO(clean)) as z:
            self.assertEqual(set(z.namelist()), {"manifest.json", "checkpoint/art-state.bin"})
            self.assertEqual(z.read("checkpoint/art-state.bin"), art_state)
            self.assertNotIn("extra", json.loads(z.read("manifest.json")))

        # Missing artStateVersion or unsupported binary version fails explicitly.
        legacy = io.BytesIO()
        with zipfile.ZipFile(legacy, "w") as z:
            z.writestr("manifest.json", json.dumps(dict(format="apksim-flight-recording/1", apkSha256=digest,
                                                        package="example.art", checkpoint=dict(id=2))))
            z.writestr("checkpoint/state.bin", b"legacy")
        with self.assertRaisesRegex(mcp.Fail, "versioned ART saved state"):
            mcp.checkpoint_bundle(legacy.getvalue(), 2, engine="art")

        bad_ver = io.BytesIO()
        with zipfile.ZipFile(bad_ver, "w") as z:
            z.writestr("manifest.json", json.dumps(manifest))
            z.writestr("checkpoint/art-state.bin", b"ARTC\x00\x00\x00\x02payload")
        with self.assertRaisesRegex(mcp.Fail, "unsupported ART saved-state format"):
            mcp.checkpoint_bundle(bad_ver.getvalue(), 2, engine="art")

        # ART restore keeps offline policy, non-seed launch options, and refuses changed APKs.
        apk = self.root.resolve() / "art-app.apk"
        apk.write_bytes(b"original-art-apk")
        art = mcp.Server(SimpleNamespace(apps=[str(apk.parent)], out=str(self.out), max=2, window=False, apksim=None, engine="art"))
        self.addCleanup(os.close, art.outdir.fd)
        self.addCleanup(os.close, art.scratchdir.fd)
        self.addCleanup(art.shutdown)
        opts = ["--permissions", "grant", "--soft-keyboard"]
        with patch.object(art, "start") as start:
            art.t_launch({"apk": str(apk), "options": opts + ["--locale", "fr-FR", "--data-file", "files/x=text:1"]})
            _, _, launch_digest, saved = start.call_args.args
            self.assertEqual(list(saved), opts)
            self.assertEqual(launch_digest, mcp.apk_digest(apk))
            art.checkpoints["c1"] = ("a1", str(apk), launch_digest, clean, saved)
            art.t_restore({"checkpoint": "c1"})
            cmd, _, _, inherited = start.call_args.args
            self.assertEqual(saved, inherited)
            self.assertIn("--engine", cmd)
            self.assertIn("--no-network", cmd)
            self.assertIn("--restore-checkpoint", cmd)
            self.assertNotIn("--data-slots", cmd)
            self.assertNotIn("--fresh", cmd)
            self.assertEqual(cmd[-len(opts) - 1:-1], opts)
            self.assertFalse(Path(cmd[cmd.index("--restore-checkpoint") + 1]).exists())
        apk.write_bytes(b"modified-art-apk")
        with self.assertRaisesRegex(mcp.Fail, "unchanged APK"):
            art.t_restore({"checkpoint": "c1"})


if __name__ == "__main__":
    unittest.main()
