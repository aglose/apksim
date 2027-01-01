#!/usr/bin/env python3
"""Check crawl-check.py's local --keep-data exercise with fake processes and a fake control connection."""
import concurrent.futures, fcntl, io, json, os, runpy, signal, socket, subprocess, sys, tempfile, time, unittest
from contextlib import ExitStack, redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import MagicMock, Mock, patch

DRIVER = Path(__file__).with_name("crawl-check.py")
DATA = Path("cache/data/dev.apksim.composeapp")
WRITTEN = "at app start: setting=written seed=null sdcard=written"


class KeepData(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        root = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="crawl driver "))).resolve()
        shared = root / "shared"
        self.out = root / "out"
        self.sentinels = []
        for name in ("ckprep-0", "ckprep-0.device", "ckprep-1", "ckprep-1.device"):
            sentinel = shared / DATA / name / "other"
            sentinel.parent.mkdir(parents=True)
            sentinel.write_bytes(b"unrelated")
            self.sentinels.append(sentinel)
        lock = stack.enter_context((shared / DATA / "ckprep-0/.lock").open("w"))
        fcntl.lockf(lock, fcntl.LOCK_EX)
        stack.enter_context(patch.dict(os.environ, HOME=str(root), APKSIM_HOME=str(shared)))
        stack.enter_context(patch.object(tempfile, "tempdir", str(root)))
        self.state = None
        self.commands, self.signals = [], []
        self.sock = MagicMock()
        self.sock.sendall.side_effect = lambda b: self.commands.append(b.decode().strip())
        self.sock.makefile.return_value.__enter__.return_value = self.sock
        self.sock.readline.side_effect = self.reply
        self.connect = stack.enter_context(patch.object(socket, "create_connection"))
        self.connect.return_value.__enter__.return_value = self.sock
        self.launch = stack.enter_context(patch.object(subprocess, "Popen", side_effect=self.start))
        stack.enter_context(patch.object(subprocess, "run", side_effect=self.other))
        stack.enter_context(patch.object(os, "killpg", side_effect=self.signal_group))
        stack.enter_context(patch.object(time, "sleep"))
        stack.enter_context(patch.object(time, "monotonic", side_effect=iter(range(5000))))
        # Only run check 11, which supplies the reference picture, and check 12 after the pool.
        pool = stack.enter_context(patch.object(concurrent.futures, "ThreadPoolExecutor"))
        pool.return_value.__enter__.return_value.submit.side_effect = self.submit
        self.main = runpy.run_path(str(DRIVER))["main"]
        stack.enter_context(patch.dict(self.main.__globals__, child_exited=self.exited, walk_1=lambda *a: ({"edges": []}, [], 0, 0)))
        self.output = io.StringIO()
        stack.enter_context(redirect_stdout(self.output))
        stack.enter_context(redirect_stderr(self.output))

    def submit(self, run, task):
        if task.__name__ == "task_state" and self.case != "docker":
            run(task)
        return Mock()

    def report(self, out, prepared):
        out.mkdir(parents=True, exist_ok=True)
        (out / "shot").write_bytes(b"prepared" if prepared else b"empty")
        screen = dict(path=dict(start="apksim://slot", steps=[]), captures={"light": "shot"},
                      texts=[WRITTEN] if prepared and self.case != "wrong values" else [])
        (out / "crawl.json").write_text(json.dumps(dict(screens=[screen], findings=[], relaunches=int(out.name == "state"),
                                                       relaunch_files={"settings.properties": 1})))

    def exited(self, proc):
        self.assertIsNone(proc.returncode, "leader reaped before group shutdown")
        if self.case == "lost child":
            raise ChildProcessError
        if proc.done:
            return True
        if proc.pid == 222:
            if self.case == "walk interrupt":
                self.case = "walk timeout"
                raise KeyboardInterrupt
            proc.done = self.case not in ("walk timeout", "descendant after TERM", "stuck group", "permission", "vanished")
        elif self.commands[-1:] == ["quit"] and self.case != "quit timeout":
            proc.done = True
        return proc.done

    def signal_group(self, pid, sig):
        proc = self.proc
        self.assertEqual(pid, proc.pid)
        self.assertIsNone(proc.returncode, "never signal a reaped group")
        self.assertTrue(self.state.exists())
        self.signals.append((pid, sig))
        if self.case == "permission":
            raise PermissionError("group signal refused")
        proc.done = self.case != "quit timeout" or sig == signal.SIGKILL
        if self.case == "vanished":
            raise ProcessLookupError
        if self.case != "stuck group" and (self.case != "descendant after TERM" or sig == signal.SIGKILL):
            proc.descendant = False

    def other(self, cmd, **kwargs):
        if cmd[0] == "/bin/ps":
            pid = self.proc.pid
            self.assertEqual(cmd[cmd.index("-g") + 1], str(pid))
            self.assertTrue(self.proc.done)
            self.assertIsNone(self.proc.returncode)
            if self.case == "lookup denied":
                raise PermissionError("cannot inspect group")
            rows = "" if self.case == "missing leader" else f"{pid} {pid} Z\n"
            if self.proc.descendant:
                rows += f"333 {pid} S\n"
            return subprocess.CompletedProcess(cmd, 0, rows, "")
        if cmd[0] not in ("docker", "cp"):
            out = Path(cmd[cmd.index("--out") + 1])
            self.assertIn(out.name, ("state", "state-ref", "state-kept"))
            self.report(out, out.name == "state-kept")
        return subprocess.CompletedProcess(cmd, 0, "arm64")

    def start(self, cmd, env, start_new_session, **kwargs):
        self.assertTrue(start_new_session)
        self.assertEqual(env["APKSIM_STANDBY"], "0")
        self.assertEqual(env["APKSIM_NO_TRAIN"], "1")
        self.assertEqual(env["APKSIM_APK_AOT"], "0")
        state = Path(env["APKSIM_HOME"])
        self.assertNotEqual(state, Path(os.environ["APKSIM_HOME"]))
        self.assertEqual(state.parent, self.out.parent)
        slot = state / DATA / "ckprep-0"
        self.assertEqual(cmd[cmd.index("--data-slots") + 1], "ckprep")
        walk = "--keep-data" in cmd
        self.proc = proc = Mock(pid=222 if walk else 111, returncode=None, done=False)
        proc.descendant = walk and self.case in ("exited leader", "descendant after TERM", "stuck group")
        marker = b"[new] depth 1: 5 screens" if walk else b"[apksim] control port 34672"
        os.write(kwargs["stdout"].fileno(), (b"secret-fixture " + marker + b"\n") * 600)

        def wait(timeout):
            self.assertGreater(timeout, 0)
            self.assertTrue(proc.done)
            self.assertFalse(proc.descendant)
            proc.returncode = int(self.case in ("exited", "died", "quit error"))
            if walk and self.case == "crawl failure":
                proc.returncode = 2
            return proc.returncode

        proc.wait.side_effect = wait
        if not walk:
            self.state, self.child = state, proc
            if self.case == "spawn stop":
                signal.getsignal(signal.SIGTERM)(signal.SIGTERM, None)
            self.assertEqual(list(state.iterdir()), [])
            self.assertIn("--headless", cmd)
            self.assertNotIn("--fresh", cmd)
            self.assertEqual(cmd[cmd.index("--control") + 1], "auto")
            slot.mkdir(parents=True)
            slot.with_suffix(".device").mkdir()
            if self.case == "exited":
                proc.done = True
            elif self.case != "no port":
                port = state / "tmp/111/control.port"
                port.parent.mkdir(parents=True)
                port.write_text("99999" if self.case == "invalid port" else "34672")
        else:
            self.assertEqual(state, self.state)
            self.assertEqual(self.child.returncode, 0)
            self.assertEqual(self.commands[-1], "quit")
            self.assertEqual(cmd[cmd.index("-j") + 1], "2")
            out = Path(cmd[cmd.index("--out") + 1])
            self.report(out, True)
            if self.case == "same picture":
                (out / "shot").write_bytes(b"empty")
            if self.case == "changed":
                (slot / "changed").touch()
            if self.case == "leftover":
                (slot.parent / "k012345671g2-0.device").mkdir()
            (out / "logs").mkdir()
            for i in (0, 1):
                data = "previous" if self.case == "stale log" and i else slot.parent
                (out / f"logs/new-instance-{i}.1.log").write_text(f"[apksim] data slot {data}/k01234567{i}g1-0 pid 123\n")
        return proc

    def reply(self, limit):
        command = self.commands[-1]
        if command == "ping":
            if self.case == "timeout":
                raise socket.timeout()
            if self.case == "interrupt":
                raise KeyboardInterrupt
            if self.case == "stop":
                signal.getsignal(signal.SIGTERM)(signal.SIGTERM, None)
            return b"not pong\n" if self.case == "bad ping" else b"pong\n"
        if command == "stats":
            if self.case == "closed":
                return b""
            if self.case == "died":
                self.child.done = True
            pid = 112 if self.case == "stale" else 111
            slot = "ckprep-1" if self.case == "fallback" else "ckprep-0"
            return f"frames=1 pid={pid} data={self.state / DATA / slot} clockAheadMs=1\n".encode()
        return b"failed not found\n" if self.case == "failed command" else b"ok result\n"

    def exercise(self, case, status=1, retain=False):
        self.case = case
        args = [str(DRIVER), "--quick", "--parallel", "2", "--out", str(self.out), "--apk", "unused",
                "--part", "walk" if case == "walk" else "sweep"]
        if case == "docker":
            args += ["--docker", "image"]
        before = signal.getsignal(signal.SIGTERM)
        with patch.object(sys, "argv", args):
            try:
                self.main()
                result = 0
            except SystemExit as e:
                result = e.code
            except KeyboardInterrupt:
                result = 130
        self.assertEqual(result, status, self.output.getvalue())
        self.assertEqual(signal.getsignal(signal.SIGTERM), before)
        for path in self.sentinels:
            self.assertEqual(path.read_bytes(), b"unrelated")
        if self.state:
            self.assertEqual(self.state.exists(), retain)
            if retain:
                self.assertIn("kept state", self.output.getvalue())
            else:
                self.assertIsNotNone(self.proc.returncode)
        self.assertNotIn("secret-fixture", self.output.getvalue())

    def test_success(self):
        self.exercise("success", 0)
        self.connect.assert_called_once_with(("127.0.0.1", 34672), timeout=5)
        self.assertEqual(self.commands, ["ping", "stats", "checked open apksim://slot", "checked wait until text=Write timeout=15000",
                                        "checked tap-text Write", "checked wait until textContains=sdcard=written timeout=15000", "quit"])
        self.assertEqual(self.launch.call_count, 2)
        self.assertEqual(self.signals, [])
        self.assertFalse(list(self.out.parent.glob("crawl-keep-*.log")))

    def test_no_input_before_identification(self):
        for case in ("exited", "no port", "invalid port", "bad ping", "closed", "timeout", "stale", "fallback",
                     "died", "interrupt", "stop"):
            with self.subTest(case=case):
                self.exercise(case, {"interrupt": 130, "stop": 143}.get(case, 1))
                self.assertEqual(self.launch.call_count, 1)
                self.assertEqual(self.connect.call_count, int(case not in ("exited", "no port", "invalid port")))
                self.assertTrue(set(self.commands) <= {"ping", "stats"})
                self.assertEqual(self.signals, [] if case in ("exited", "died") else [(111, signal.SIGTERM)])
                self.reset()

    def reset(self):
        self.commands.clear()
        self.signals.clear()
        self.launch.reset_mock()
        self.connect.reset_mock()
        self.main.__globals__["failures"].clear()

    def test_stop_during_spawn(self):
        self.exercise("spawn stop", 143)
        self.assertEqual(self.commands, [])
        self.assertEqual(self.signals, [(111, signal.SIGTERM)])

    def test_walk_interrupt(self):
        self.exercise("walk interrupt", 130)
        self.assertEqual(self.signals, [(222, signal.SIGTERM)])

    def test_command_failure(self):
        self.exercise("failed command")
        self.assertNotIn("quit", self.commands)
        self.assertEqual(self.launch.call_count, 1)

    def test_shutdown_error(self):
        self.exercise("quit error")
        self.assertEqual(self.launch.call_count, 1)
        self.assertEqual(self.signals, [])

    def test_shutdown_timeout(self):
        self.exercise("quit timeout")
        self.assertEqual(self.launch.call_count, 1)
        self.assertEqual(self.signals, [(111, signal.SIGTERM), (111, signal.SIGKILL)])

    def test_walk_timeout(self):
        self.exercise("walk timeout")
        self.assertEqual(self.signals, [(222, signal.SIGTERM)])

    def test_walk_failures(self):
        for case in ("crawl failure", "changed", "leftover", "stale log", "wrong values", "same picture"):
            with self.subTest(case=case):
                self.exercise(case)
                self.assertEqual(self.launch.call_count, 2)
                self.reset()
                self.out = self.out.with_name(case)

    def test_external_reaper(self):
        original = signal.getsignal
        with patch.object(signal, "getsignal", side_effect=lambda s: signal.SIG_IGN if s == signal.SIGCHLD else original(s)):
            self.exercise("external reaper")
        self.launch.assert_not_called()
        self.assertEqual(self.signals, [])

    def test_exited_leader(self):
        self.exercise("exited leader", 0)
        self.assertEqual(self.signals, [(222, signal.SIGTERM)])
        self.assertFalse(self.proc.descendant)

    def test_descendant_ignores_term(self):
        self.exercise("descendant after TERM")
        self.assertEqual(self.signals, [(222, signal.SIGTERM), (222, signal.SIGKILL)])
        self.assertFalse(self.proc.descendant)

    def test_cannot_confirm_shutdown(self):
        for case in ("permission", "lookup denied", "missing leader", "lost child", "stuck group"):
            with self.subTest(case=case):
                self.exercise(case, retain=True)
                expected = {"permission": [signal.SIGTERM], "stuck group": [signal.SIGTERM, signal.SIGKILL]}
                self.assertEqual(self.signals, [(222, sig) for sig in expected.get(case, [])])
                self.reset()
                self.out = self.out.with_name(case)

    def test_group_disappears_before_term(self):
        self.exercise("vanished")
        self.assertEqual(self.signals, [(222, signal.SIGTERM)])

    def test_unconfirmed_disappearance(self):
        with patch.object(os, "killpg", side_effect=ProcessLookupError) as kill:
            self.exercise("vanished", retain=True)
        kill.assert_called_once_with(222, signal.SIGTERM)

    def test_private_failure_notes(self):
        existing = self.out.parent / "crawl-keep-old.log"
        existing.write_text("untouched")
        for case, marker in (("timeout", "[apksim] control port"), ("walk timeout", "[new] depth 1")):
            self.exercise(case)
            logs = set(self.out.parent.glob("crawl-keep-*.log")) - {existing}
            self.assertEqual(len(logs), 1)
            log = logs.pop()
            self.assertEqual(log.stat().st_mode & 0o777, 0o600)
            self.assertLess(log.stat().st_size, 2048)
            self.assertIn(str(log), self.output.getvalue())
            self.assertIn(marker, log.read_text())
            self.assertNotIn("secret-fixture", log.read_text())
            self.assertEqual(existing.read_text(), "untouched")
            log.unlink()
            self.reset()

    def test_walk_only(self):
        self.exercise("walk", 0)
        self.launch.assert_not_called()

    def test_docker(self):
        self.exercise("docker", 0)
        self.launch.assert_not_called()


if __name__ == "__main__":
    unittest.main()
