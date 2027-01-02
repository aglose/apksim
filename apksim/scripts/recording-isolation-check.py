#!/usr/bin/env python3
"""Run the recording drivers against synthetic stores, control replies and bundles. No APK or simulator."""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch
import zipfile


def driver(name, root):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.ROOT = str(root)
    return module


def bundle(path, manifest):
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("manifest.json", json.dumps(manifest))
        z.writestr("checkpoint/data.zip", b"")
        z.writestr("input.jsonl", b"")
        z.writestr("logcat.txt", b"")


class Isolation(unittest.TestCase):
    prefix = "driver-"

    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.root = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix=self.prefix))).resolve()
        # tempfile caches the parent on first use. Give the drivers an actual scratch path under this fixture.
        stack.enter_context(patch.object(tempfile, "tempdir", str(self.root)))
        self.work = self.root / "work"
        self.out = self.root / "out"
        self.out.mkdir()
        stack.enter_context(patch.dict(os.environ, HOME=str(self.root), TMPDIR=str(self.root),
                                       APKSIM_HOME=str(self.root / "custom"),
                                       APKSIM_DEVICE_PROFILE=str(self.root / "device.json"), APKSIM_NO_DEFAULTS="",
                                       APKSIM_SECRETS_KEY_FILE=str(self.root / "unused.key")))
        stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self.states = set()

    def state(self, env):
        state = Path(env.get("APKSIM_HOME", self.work))
        self.states.add(state)
        return state

    def launch_state(self, env):
        # The Mac launcher protects HOME. Disable saved settings without moving that boundary.
        self.assertEqual(env["HOME"], str(self.root))
        self.assertEqual(env["APKSIM_DEVICE_PROFILE"], "")
        self.assertEqual(env["APKSIM_NO_DEFAULTS"], "1")
        self.assertEqual(env["APKSIM_STANDBY"], "0")
        scratch = Path(env["TMPDIR"])
        self.assertNotEqual(scratch, self.root)
        state = self.state(env)
        self.assertEqual(state.parent, scratch)
        return state

    def explicit_save(self, cmd, cwd):
        # Control splits on whitespace. FlightRecorder takes one filename and Storage resolves it against user.dir.
        self.assertEqual(len(cmd.split()), 4, cmd)
        return cwd / cmd.split()[3]

    def test_secrets(self):
        self.secrets()

    def test_no_container_secrets(self):
        m = driver("replay-check", self.root)
        sentinel = self.out / "untouched"
        sentinel.touch()
        args = ["replay-check.py", "app.apk", str(self.out), "--secrets", "--image", "stand-in"]
        with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()), \
                patch.object(subprocess, "run", side_effect=AssertionError), self.assertRaises(SystemExit) as exit:
            m.main()
        self.assertEqual(exit.exception.code, 2)
        self.assertTrue(sentinel.exists())

    def test_failed_inventory(self):
        self.secrets(fail=1)

    def test_failed_second_inventory(self):
        self.secrets(fail=2)

    def test_interrupted_replay(self):
        self.secrets(interrupt=True)

    def secrets(self, fail=0, interrupt=False):
        m = driver("replay-check", self.root)
        m.a = Mock(out=str(self.out), apk="app.apk", image=None)
        stored = self.root / "custom" / "secrets"
        stored.mkdir(parents=True)
        old, peer, own = ("a" * 32, "b" * 32, "c" * 32)
        (stored / old).touch()
        journal = self.work / "replay/rp123456789abc/input.jsonl"
        lists = 0
        launches = []
        cwd = None
        watcher = Mock()

        def run(cmd, env=os.environ, **kwargs):
            nonlocal lists
            state = self.state(env)
            self.assertEqual(Path(env["APKSIM_SECRETS_KEY_FILE"]), state.parent / "secrets.key")
            if cmd[1:3] == ["rec", "secrets"]:
                self.assertEqual(Path(env["HOME"]), state.parent)
                self.assertNotEqual(Path(env["HOME"]), self.root)
                if cmd[3] == "on":
                    return subprocess.CompletedProcess(cmd, 0, f"on: {env['APKSIM_SECRETS_KEY_FILE']} in {state}/secrets", "")
                if cmd[3] == "forget":
                    self.fail("cleanup must not request removal by ID")
                if cmd[3] == "list":
                    lists += 1
                    ids = sorted(p.name for p in (state / "secrets").glob("*"))
                    if lists == fail:
                        return subprocess.CompletedProcess(cmd, 2, "\n".join(ids), "inventory failed")
                    return subprocess.CompletedProcess(cmd, 0, "\n".join(ids) or "none", "")
            self.launch_state(env)
            self.assertIn("--headless", cmd)
            return subprocess.CompletedProcess(cmd, 2, "", "cannot be used with --network; x is typed for passwords (a live replay")

        def start(cmd, stdout, env, **kwargs):
            nonlocal cwd
            cwd = Path(kwargs["cwd"])
            self.assertTrue(cwd.is_dir())
            self.assertIn("--headless", cmd)
            state = self.launch_state(env)
            launches.append(state)
            key = "none.key" if Path(stdout.name).stem == "secrets-d" else "secrets.key"
            self.assertEqual(Path(env["APKSIM_SECRETS_KEY_FILE"]), state.parent / key)
            if "--rec" in cmd:
                public = state.parent / ".apksim-secrets/public.key"
                self.assertEqual(env["_JAVA_OPTIONS"], f'-Dapksim.rec.seal="{public}"')
            stdout.write("[apksim] control port 1234\n")
            stdout.close()
            return Mock(wait=Mock(return_value=0))

        def control(cmd):
            if cmd.startswith("rec save "):
                state = launches[-1]
                path = self.explicit_save(cmd, cwd)
                self.assertEqual(path.parent, state)  # the Mac sandbox allows explicit saves here
                (stored / peer).touch()
                (state / "secrets").mkdir(exist_ok=True, parents=True)
                (state / "secrets" / own).touch()
                bundle(path, {"secrets": {"id": own, "items": [{"name": "s1", "length": len(m.PASSWORD)}]}})
                with zipfile.ZipFile(path, "a") as z:
                    z.writestr("network.har", "/v1/signin")
            return "checkpoint #1 KB in"

        def report(name):
            log = self.out / (name + ".log")
            log.write_text("x is typed")
            if name == "secrets-tampered":
                if interrupt:
                    raise RuntimeError("interrupted")
                journal.parent.mkdir(parents=True)
                journal.write_bytes(b"peer")
                local = launches[-1] / "replay/rp000000000000/input.jsonl"
                local.parent.mkdir(parents=True)
                local.write_bytes(b"test")
                for _ in range(100):
                    if local.read_bytes() != b"test" or journal.read_bytes() != b"peer":
                        break
                    threading.Event().wait(0.01)
                if local.read_bytes() == b"test\n":
                    log.write_text("input.jsonl changed after it was unpacked")
            matched = "redacted-input" if name == "secrets-short" else "exact"
            return {"requests": {"entries": [{"url": "/v1/signin", "matched": [matched]}]},
                    ("secretInput" if name == "secrets-a" else "redactedInput"): len(m.PASSWORD)}

        drive = Mock(side_effect=control)
        drive.wait_text.return_value = "signin: 200 Welcome, ada"
        with patch.object(subprocess, "run", run), patch.object(subprocess, "Popen", start), \
                patch.object(m, "Drive", return_value=drive), patch.object(m, "report", report), \
                patch.object(m, "time", Mock(time=lambda: 0)):
            if interrupt:
                with patch.object(threading, "Thread", return_value=watcher), self.assertRaisesRegex(RuntimeError, "interrupted"):
                    m.secrets_checks(123, Mock())
                watcher.join.assert_called_once()
            else:
                m.secrets_checks(123, Mock())
        self.assertTrue((stored / old).exists())
        if launches:
            self.assertTrue((stored / peer).exists())
        if fail:
            self.assertTrue(m.problems)
            self.assertEqual(lists, fail)
            self.assertEqual(len(launches), 3 if fail == 2 else 0)
        else:
            if not interrupt:
                self.assertEqual(journal.read_bytes(), b"peer")
            self.assertTrue((self.out / "secrets.apkrec").is_file())
            self.assertEqual(m.problems, [])
            self.assertEqual(lists, 2)
        self.assertEqual(len(self.states), 1)
        self.assertFalse(self.states.pop().exists())

    def test_saved_pair(self):
        m = driver("rec-check", self.root)
        folder = self.root / "screenshots"
        folder.mkdir()
        first, second = folder / "one.apkrec", folder / "two.apkrec"
        outside = self.root / "unrelated.apkrec"
        for path in (first, second, outside):
            path.touch()
        link = folder / "link.apkrec"
        link.symlink_to(outside)
        reply = f"saving {first} (20 s, from checkpoint #1)"
        self.assertEqual(m.saved_pair(reply, f"saving {second} (20 s, no checkpoint)", folder), [first, second])
        for path in (first, outside, link):
            self.assertFalse(m.saved_pair(reply, f"saving {path} (20 s, no checkpoint)", folder))
        self.assertFalse(m.saved_pair(reply, f"saving {second}", folder))

    def test_missing_crash(self):
        self.crash("missing")

    def test_concurrent_crash(self):
        self.crash("good")

    def test_invalid_crash(self):
        for mode in ("wrong", "stale", "ambiguous", "bad-exit", "no-checkpoint"):
            with self.subTest(mode=mode):
                self.crash(mode)

    def crash(self, mode):
        m = driver("rec-check", self.root)
        old = self.work / "screenshots/old-crash.apkrec"
        peer = old.with_name("peer-crash.apkrec")
        manifest = {"package": "dev.apksim.composeapp", "crash": "RuntimeException", "checkpoint": {}}
        bundle(old, manifest)
        os.utime(old, (1, 1))
        saves = 0
        state = None
        checkpoints = ["first"]
        rest_stage = False
        stages = []
        cwd = None

        def start(cmd, stdout, env=os.environ, **kwargs):
            nonlocal state, cwd, rest_stage
            if cmd[0] == sys.executable:
                stdout.write("ready 1234\n")
            else:
                self.assertIn("--headless", cmd)
                self.assertIn("--no-autofill", cmd)
                self.assertNotIn("APKSIM_SECRETS_KEY_FILE", env)
                cwd = Path(kwargs["cwd"])
                self.assertTrue(cwd.is_dir())
                state = self.launch_state(env)
                stages.append(state)
                rest_stage = "--rec-checkpoint" in cmd and cmd[cmd.index("--rec") + 1] == "input"
                if len(stages) == 1:
                    bundle(state / "screenshots/earlier-crash.apkrec", manifest)
                if "input,logcat,screen" in cmd:
                    self.assertNotIn(state, stages[:-1])
                    self.assertFalse((state / "screenshots").exists())
                stdout.write("(before input")
                if "input,logcat,screen" in cmd and mode != "missing":
                    package = "other.app" if mode == "wrong" else manifest["package"]
                    target = state / "screenshots/test-crash.apkrec"
                    man = dict(manifest, package=package)
                    if mode == "no-checkpoint":
                        del man["checkpoint"]
                    bundle(target, man)
                    if mode == "stale":
                        os.utime(target, (1, 1))
                    if mode == "ambiguous":
                        bundle(target.with_name("second-crash.apkrec"), man)
                    bundle(peer, manifest)
            stdout.close()
            return Mock(wait=Mock(return_value=0 if mode == "bad-exit" else 10))

        def control(cmd):
            nonlocal saves
            if cmd.startswith("rec save "):
                saves += 1
                path = state / f"screenshots/{saves}.apkrec" if cmd == "rec save 20" else self.explicit_save(cmd, cwd)
                self.assertEqual(path.parent, state / ("screenshots" if cmd == "rec save 20" else "bundles"))
                bundle(path, manifest)
                info = "no checkpoint" if saves == 2 else "from checkpoint #1"
                return f"saving {path} ({cmd.split()[2]} s, {info})"
            if cmd == "tap 130 1690" and rest_stage:
                checkpoints.append("periodic")
            if cmd == "tap 300 1690" and "periodic" in checkpoints:
                checkpoints.append("before input")
            if cmd == "rec":
                return ("rec: input logcat net db screen; last save: 1 KB in; one is due, waiting; the screen is drawing " +
                        " ".join(f"#1 0s ago ({why})" for why in checkpoints))
            return {"rec checkpoint now": "checkpoint #1", "rec checkpoint verify": " ok: MainActivity data ",
                    "rec off screen": "screen: off", "rec on screen": "screen: on", "rec off logcat": "logcat: off",
                    "rec clear": "cleared"}.get(cmd, "ok")

        drive = Mock(side_effect=control)
        drive.wait_text.side_effect = lambda prefix: prefix + " 200"
        drive.nodes.return_value = "Trips"
        with patch.object(sys, "argv", ["rec-check.py", "app.apk", str(self.out)]), \
                patch.object(subprocess, "run"), patch.object(subprocess, "Popen", start), \
                patch.object(m.socket, "create_connection", side_effect=OSError), patch.object(m, "time", Mock(time=lambda: 1000)), \
                patch.object(m, "Drive", return_value=drive), patch.object(m, "check_bundle"):
            if mode == "good":
                m.main()
            else:
                with self.assertRaises(SystemExit) as exit:
                    m.main()
                self.assertEqual(exit.exception.code, 1)
                self.assertEqual(len(m.problems), 1, m.problems)
        self.assertTrue(self.states and all(not state.exists() for state in self.states))
        self.assertTrue(old.exists())
        if mode != "missing":
            self.assertTrue(peer.exists())
        for name in ("window", "cleared", "latest", "quit", "2", "3"):
            self.assertTrue((self.out / "bundles" / (name + ".apkrec")).is_file(), name)
        files = list((self.out / "bundles").glob("*-crash.apkrec"))
        self.assertEqual([p.name for p in files], ["test-crash.apkrec"] if mode == "good" else [])


class SpacedIsolation(Isolation):
    prefix = "driver isolation "


if __name__ == "__main__":
    unittest.main()
