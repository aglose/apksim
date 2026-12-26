#!/usr/bin/env python3
"""Check direct snapshot launches with synthetic slots and pictures. No simulator, APK or socket needed."""
import contextlib
from concurrent.futures import ThreadPoolExecutor
import io
import itertools
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import snapshot


class SnapshotState(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.root = Path(stack.enter_context(tempfile.TemporaryDirectory())).resolve()
        self.state = self.root / "caller state"
        stack.enter_context(patch.dict(os.environ, HOME=str(self.root), APKSIM_HOME=str(self.state), clear=True))
        stack.enter_context(patch.object(snapshot, "ROOT", str(self.root)))
        stack.enter_context(patch.object(tempfile, "tempdir", str(self.root)))
        (self.root / "apksim").touch()
        (self.root / "input").touch()
        self.spec = self.root / "spec.json"
        self.spec.write_text(json.dumps({"apk": "input", "goldens": "expected pictures",
                                        "matrix": {"appearance": ["light", "dark"]}, "screens": [{"name": "home"}]}))
        self.launches = []
        self.lock = threading.Lock()
        self.barrier = None
        self.stuck = False
        self.probe = None
        stack.enter_context(patch.object(subprocess, "Popen", self.launch))
        stack.enter_context(patch.object(snapshot.socket, "create_connection", return_value=Mock()))
        stack.enter_context(patch.object(snapshot.Worker, "send", self.reply))
        stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self.errors = stack.enter_context(contextlib.redirect_stderr(io.StringIO()))

    def sentinels(self, state):
        markers = [state / "cache/data/pkg" / (slot + suffix) / "marker"
                   for slot in ("default", "instance-1", "chosen-0") for suffix in ("", ".device")]
        for marker in markers:
            marker.parent.mkdir(parents=True)
            marker.write_text("kept")
        return markers

    def launch(self, cmd, *, stdout, env, **kwargs):
        # Model Storage's first free slot while both workers hold theirs, and mark what --fresh would clear.
        self.assertEqual(kwargs["stderr"], subprocess.STDOUT)
        state = Path(env.get("APKSIM_HOME") or snapshot.state_dir())
        self.assertIn(self.root, state.resolve().parents)
        cache = state / "cache"
        for option, value in zip(cmd, cmd[1:]):
            if option == "--jvm" and value.startswith("-Dapksim.cacheRoot="):
                cache = Path(value.split("=", 1)[1])
        self.assertIn(self.root, cache.resolve().parents)
        with self.lock:
            i = sum(s == state for s, _, _ in self.launches)
            self.launches.append((state, cmd, env))
        slot = "default" if i == 0 else f"instance-{i}"
        if "--data-slots" in cmd:
            slot = cmd[cmd.index("--data-slots") + 1] + "-0"
        if "--fresh" in cmd:
            for suffix in ("", ".device"):
                folder = cache / "data/pkg" / (slot + suffix)
                folder.mkdir(parents=True, exist_ok=True)
                (folder / "marker").write_text("fresh")
        if self.probe:
            self.probe(state, cache, cmd)
        if self.barrier:
            self.barrier.wait(timeout=5)
        print("[apksim] control port 1234", file=stdout, flush=True)
        proc = Mock()
        proc.poll.return_value = None
        if self.stuck:
            proc.wait.side_effect = subprocess.TimeoutExpired(cmd, 1)
        else:
            proc.wait.side_effect = lambda timeout: setattr(proc.poll, "return_value", proc.poll.return_value or 0)
        return proc

    def reply(self, cmd):
        if cmd.startswith("shot "):
            Path(cmd.split()[-1]).write_bytes(b"picture")
        if cmd.startswith("diff "):
            Path(cmd.split()[3]).write_bytes(b"difference")
            return "size 1x1 pixels=1 total=1 maxDelta=255"
        return {"ping": "pong", "stats": "frames=1"}.get(cmd, "ok")

    def invoke(self, *args, code=0):
        self.launches.clear()
        with patch.object(sys, "argv", ["snapshot.py", str(self.spec), "-j", "1", *args]), self.assertRaises(SystemExit) as e:
            snapshot.main()
        self.assertEqual(e.exception.code, code)

    def test_parallel_slots_and_report(self):
        markers = self.sentinels(self.state)
        self.barrier = threading.Barrier(2)
        self.invoke("-j", "2", "--update")
        self.assertEqual([p.read_text() for p in markers], ["kept"] * len(markers))
        self.assertEqual(len(self.launches), 2)
        self.assertEqual(len({s for s, _, _ in self.launches}), 1)
        for state, cmd, env in self.launches:
            self.assertFalse(state.exists())
            self.assertIn("--fresh", cmd)
            self.assertIn("--snapshot", cmd)
            self.assertIn("--headless", cmd)
            self.assertEqual(env["APKSIM_STANDBY"], "0")
            self.assertEqual(env["APKSIM_NO_TRAIN"], "1")
            self.assertEqual(env["APKSIM_APK_AOT"], "0")
            self.assertNotIn("APKSIM_NOCACHE", env)
        self.assertEqual(os.environ["APKSIM_HOME"], str(self.state))
        report, = (self.state / "snapshots").glob("*/results.json")
        self.assertEqual(json.loads(report.read_text())["counts"], {"new": 2})
        out = self.root / "another report"
        self.barrier = None
        self.invoke("--out", str(out))
        self.assertEqual(json.loads((out / "results.json").read_text())["counts"], {"match": 2})
        self.assertTrue((out / "report.html").is_file())
        self.assertIn("control port", (out / "logs/instance-0.log").read_text())
        rel = "home/phone-dark-en-US-1.png"
        (self.root / "expected pictures" / rel).write_bytes(b"changed")
        self.invoke("--out", str(out), code=1)
        self.assertEqual(json.loads((out / "results.json").read_text())["counts"], {"match": 1, "mismatch": 1})
        self.assertEqual((out / "diff" / rel).read_bytes(), b"difference")

    def test_concurrent_runs(self):
        self.barrier = threading.Barrier(2)
        with patch.object(sys, "argv", ["snapshot.py", str(self.spec), "-j", "1"]), \
                patch.object(snapshot.time, "strftime", return_value="same-second"), ThreadPoolExecutor(2) as pool:
            runs = [pool.submit(snapshot.main) for _ in range(2)]
            for run in runs:
                with self.assertRaises(SystemExit) as e:
                    run.result(timeout=10)
                self.assertEqual(e.exception.code, 1)  # no goldens
        self.assertEqual(len({s for s, _, _ in self.launches}), 2)
        self.assertTrue(all(not s.exists() for s, _, _ in self.launches))
        self.assertEqual(len(list((self.state / "snapshots").glob("same-second*/results.json"))), 2)

    def test_checkout_and_release_with_explicit_options(self):
        del os.environ["APKSIM_HOME"]
        for installed in (False, True):
            if installed:
                (self.root / "work/release").touch()
            parent = Path(snapshot.state_dir())
            markers = self.sentinels(parent)
            options = ["--data-slots", "chosen", "--anim-scale", "1"]
            self.invoke("--update", "--", *options)
            state, cmd, env = self.launches[0]
            self.assertEqual(cmd[-5:-1], options)
            self.assertEqual(env.get("APKSIM_SKINS_DIR"), str(parent / "skins") if installed else None)
            self.assertEqual([p.read_text() for p in markers], ["kept"] * len(markers))
            self.assertFalse(state.exists())
            self.assertTrue(list((parent / "snapshots").glob("*/report.html")))

    def test_unreaped_instance_and_next_run(self):
        self.stuck = True
        def stuck(*args, **kwargs):
            proc = self.launch(*args, **kwargs)
            self.writer = os.dup(kwargs["stdout"].fileno())
            self.addCleanup(os.close, self.writer)
            return proc

        with patch.object(subprocess, "Popen", stuck):
            self.invoke("--update", "--out", str(self.root / "first"), code=2)
        os.write(self.writer, b"still running")
        self.assertIn("still running", (self.root / "first/logs/instance-0.log").read_text())
        self.assertIn("did not exit", self.errors.getvalue())
        old = self.launches[0][0]
        marker = old / "data/pkg/default/marker"
        marker.write_text("in use")
        self.stuck = False
        self.invoke("--update", "--out", str(self.root / "next"))
        self.assertNotEqual(old, self.launches[0][0])
        self.assertEqual(marker.read_text(), "in use")

    def test_settings_and_startup_cache(self):
        # Synthetic state only. Model Host's noAutofill check and Autofill.load's parent lookup.
        setting = self.state / "autofill/pkg.properties"
        setting.parent.mkdir(parents=True)
        setting.write_bytes(b"synthetic-setting")
        framework = self.state / "cache/framework"
        framework.mkdir(parents=True)
        source = framework / "resources-f00-8.arsc"
        source.write_bytes(b"resource")
        (framework / "cp-1234567890abcdef.idx").symlink_to(source)
        (framework / "unrelated").write_bytes(b"unrelated")
        for name, value in (("app.aot", "archive"), ("app.aot.root", str(self.root)), ("app.aot.release", "v1")):
            (self.state / name).write_text(value)
        (self.root / "work").mkdir()
        (self.root / "work/release").write_text("v1")
        observed = []

        def probe(home, cache, cmd):
            self.assertEqual(home.stat().st_mode & 0o777, 0o700)
            self.assertEqual(cache, home)
            self.assertFalse((home / "autofill").is_symlink())
            self.assertFalse((home / "autofill").exists())
            self.assertEqual(cache.parent, self.state)
            observed.append(None if "--no-autofill" in cmd else (cache.parent / "autofill/pkg.properties").read_bytes())
            for name in ("app.aot", "app.aot.root", "app.aot.release"):
                copy, original = home / name, self.state / name
                self.assertEqual(copy.read_bytes(), original.read_bytes())
                self.assertEqual(copy.stat().st_mtime_ns, original.stat().st_mtime_ns)
                self.assertFalse(copy.samefile(original))
            table = cache / "framework" / source.name
            self.assertEqual(set(table.parent.iterdir()), {table})
            self.assertEqual(table.read_bytes(), b"resource")
            table.write_bytes(b"local")
            (home / "app.aot").write_bytes(b"local")

        self.probe = probe
        self.invoke("--update")
        self.invoke("--", "--no-autofill")
        self.assertEqual(observed, [b"synthetic-setting", None])
        self.assertEqual(setting.read_bytes(), b"synthetic-setting")
        self.assertEqual(source.read_bytes(), b"resource")
        self.assertEqual((self.state / "app.aot").read_bytes(), b"archive")
        for path in (self.state / "snapshots").rglob("*"):
            if path.is_file():
                self.assertNotIn(b"synthetic-setting", path.read_bytes())

    def test_refuse_redirected_slots(self):
        for prop in ("-Dapksim.cacheRoot", "-Dapksim.cacheRoot=other"):
            self.invoke("--", "--jvm", prop, code=2)
            self.assertFalse(self.launches)
        with patch.dict(os.environ, _JAVA_OPTIONS="-Dapksim.cacheRoot=other"):
            self.invoke(code=2)
            self.assertFalse(self.launches)
        self.invoke("--out", str(self.state), code=2)
        self.assertFalse(self.launches)

    def test_private_diagnostics(self):
        def failed(*args, **kwargs):
            proc = self.launch(*args, **kwargs)
            print("worker crash summary", file=kwargs["stdout"])
            proc.poll.return_value = 134
            return proc

        for kind in ("native", "recording"):
            def crash(home, cache, cmd):
                if kind == "native":
                    path = home / "tmp/1234/hs_err_pid1234.log"
                else:
                    folder = Path(cmd[cmd.index("--rec-crash-dir") + 1])
                    self.assertIn(home, folder.parents)
                    path = folder / (cmd[cmd.index("--rec-crash-id") + 1] + ".apkrec")
                path.parent.mkdir(parents=True)
                path.write_bytes(b"private diagnostic")
                self.diagnostic = path

            self.probe = crash
            out = self.root / kind
            with patch.object(subprocess, "Popen", failed):
                self.invoke("--out", str(out), code=2)
            self.assertIn(str(self.launches[0][0]), self.errors.getvalue())
            self.assertEqual(self.diagnostic.read_bytes(), b"private diagnostic")
            self.assertIn("worker crash summary", (out / "logs/instance-0.log").read_text())
            for path in out.rglob("*"):
                if path.is_file():
                    self.assertNotIn(b"private diagnostic", path.read_bytes())

    def test_failed_start(self):
        def early_exit(*args, **kwargs):
            proc = self.launch(*args, **kwargs)
            home = self.launches[0][0]
            self.assertTrue((home / "app.aot").is_file())
            (home / "tmp/1234").mkdir(parents=True)
            print("startup failed", file=kwargs["stdout"])
            proc.poll.return_value = 7
            return proc

        self.state.mkdir()
        (self.state / "app.aot").write_bytes(b"archive")
        out = self.root / "report"
        with patch.object(subprocess, "Popen", early_exit):
            self.invoke("--out", str(out), code=2)
        self.assertIn("startup failed", (out / "logs/instance-0.log").read_text())
        self.assertFalse(self.launches[0][0].exists())
        self.assertEqual((self.state / "app.aot").read_bytes(), b"archive")
        self.assertEqual(json.loads((out / "results.json").read_text())["counts"], {"error": 2})

    def test_mixed_workers(self):
        def mixed(cmd, **kwargs):
            proc = self.launch(cmd, **kwargs)
            device = cmd[cmd.index("--device") + 1]
            print("worker", device, file=kwargs["stdout"], flush=True)
            if device == "tablet":
                proc.poll.return_value = 7
            return proc

        spec = json.loads(self.spec.read_text())
        spec["matrix"] = {"device": ["phone", "tablet"]}
        self.spec.write_text(json.dumps(spec))
        out = self.root / "report"
        previous = os.umask(0o022)
        try:
            with patch.object(subprocess, "Popen", mixed):
                self.invoke("-j", "2", "--out", str(out), "--update", code=2)
        finally:
            os.umask(previous)
        self.assertEqual(json.loads((out / "results.json").read_text())["counts"], {"new": 1, "error": 1})
        for i, device in enumerate(("phone", "tablet")):
            log = out / f"logs/instance-{i}.log"
            self.assertIn("worker " + device, log.read_text())
            self.assertTrue(log.stat().st_mode & 0o004)  # CI copies container-owned logs as the host runner

    def test_split_port_line(self):
        def verbose(cmd, **kwargs):
            os.write(kwargs["stdout"].fileno(), b"x" * (65536 - len(b"[apksim] control port 12")))
            return self.launch(cmd, **kwargs)

        with patch.object(subprocess, "Popen", verbose):
            self.invoke("--update")
        self.assertEqual(snapshot.socket.create_connection.call_args.args[0][1], 1234)

    def test_timeout(self):
        out = self.root / "report"
        with patch.object(snapshot.time, "time", side_effect=itertools.count(0, 200)):
            self.invoke("--out", str(out), code=2)
        self.assertIn("control port", (out / "logs/instance-0.log").read_text())
        self.assertIn("did not answer", (out / "results.json").read_text())

    def test_log_destinations(self):
        other = self.root / "unrelated"
        other.write_text("kept")
        for kind in ("link", "hardlink"):
            out = self.root / kind
            log = out / "logs/instance-0.log"
            log.parent.mkdir(parents=True)
            if kind == "link":
                log.symlink_to(other)
            else:
                os.link(other, log)
            self.invoke("--update", "--out", str(out))
            self.assertEqual(other.read_text(), "kept")
            self.assertIn("control port", log.read_text())
        out = self.root / "redirect"
        out.mkdir()
        (out / "logs").symlink_to(self.root)
        self.invoke("--out", str(out), code=2)
        self.assertFalse(self.launches)
        self.assertFalse((self.root / "instance-0.log").exists())

    def test_interrupted_join(self):
        join = threading.Thread.join

        def interrupt(thread):
            join(thread)
            raise KeyboardInterrupt

        with patch.object(threading.Thread, "join", interrupt), self.assertRaises(KeyboardInterrupt):
            self.invoke("--update")
        old = self.launches[0][0]
        self.invoke("--out", str(self.root / "retry"))
        self.assertNotEqual(old, self.launches[0][0])
        self.assertTrue(old.exists())

    def test_replaced_directory(self):
        quit_worker = snapshot.Worker.quit

        def replace(worker):
            quit_worker(worker)
            state = self.launches[0][0]
            state.rename(self.root / "moved")
            state.mkdir()
            (state / "other").write_text("kept")

        with patch.object(snapshot.Worker, "quit", replace):
            self.invoke("--update", "--out", str(self.root / "report"))
        self.assertEqual((self.launches[0][0] / "other").read_text(), "kept")

    def test_shared_worker_keeps_callers_state(self):
        (self.root / "logs").mkdir()
        ctx = dict(out=str(self.root), apk="input", spec={}, apksim=[], fresh=False, snapshot=False)
        worker = snapshot.Worker(0, [{"device": "phone"}], ctx)
        worker.own_options = ["--data-slots", "prepared"]
        worker.start()
        worker.quit()
        state, cmd, env = self.launches[0]
        self.assertEqual(state, self.state)
        self.assertNotIn("--fresh", cmd)
        self.assertEqual(cmd[-3:-1], worker.own_options)
        self.assertNotIn("APKSIM_NO_TRAIN", env)


if __name__ == "__main__":
    unittest.main()
