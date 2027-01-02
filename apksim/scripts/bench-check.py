#!/usr/bin/env python3
"""Exercise bench.py's Windows ART pipes, control channel and timeouts without a JDK."""
from contextlib import redirect_stderr, redirect_stdout
import io, os, runpy, subprocess, sys, threading, time, unittest
from pathlib import Path
from unittest import mock

import art_jdk

BENCH = Path(__file__).with_name("bench.py")
CHILD = r"""
import socket, sys, time
assert "--headless" in sys.argv and "--no-network" in sys.argv
name = sys.argv[-1]
if name == "hung.apk":
    time.sleep(15)
# ART writes UTF-8. The second byte of Á is undefined in cp1252.
sys.stderr.buffer.write("diagnostic Á\n".encode("utf-8"))
if name.startswith("missing"):
    sys.exit(2)
if "--control" in sys.argv:
    server = socket.socket()
    server.bind(("127.0.0.1", 0))
    server.listen()
    server.settimeout(5)
    print("[apksim] control port", server.getsockname()[1], file=sys.stderr)
print("[apksim] first-frame 42 ms", file=sys.stderr)
if "--control" in sys.argv:
    for command in ("stats", "quit"):
        with server.accept()[0] as client:
            assert client.makefile().readline().strip() == command
            client.sendall(b"footprintMb=67oops\n" if name == "bad stats.apk" else b"footprintMb=67\n")
"""


@unittest.skipUnless(os.name == "nt", "Windows launches the JAR directly")
class BenchTest(unittest.TestCase):
    def bench(self, *args):
        argv = [str(BENCH), "1", "--engine", "art", "--cold", "--headless", *args]
        out = io.TextIOWrapper(io.BytesIO(), encoding="cp1252")
        err = io.StringIO()
        with mock.patch.object(art_jdk, "windows_launcher", return_value=[sys.executable, "-c", CHILD]), \
                mock.patch.object(sys, "argv", argv), mock.patch.object(time, "sleep"), \
                redirect_stdout(out), redirect_stderr(err), self.assertRaises(SystemExit) as exit:
            runpy.run_path(str(BENCH))
        out.flush()
        self.assertEqual(exit.exception.code, 1)
        return out.buffer.getvalue().decode("cp1252"), err.getvalue()

    def test_failed_apk_does_not_lose_next_sample(self):
        for options in ([], ["--mem"]):
            with self.subTest(options=options):
                out, err = self.bench(*options, "missing \u30a2.apk", "good app.apk")
                self.assertIn("diagnostic Á", err)
                self.assertNotIn("Traceback", err)
                self.assertIn("cold FAILED", out)
                self.assertRegex(out, r"good app.apk +cold +first frame median +42 ms")
                if options:
                    self.assertIn("footprint median 67 MiB", out)

    def test_bad_stats_still_quits_cleanly(self):
        out, err = self.bench("--mem", "bad stats.apk")
        self.assertIn("FAILED", out)
        self.assertNotIn("footprint median", out)
        self.assertIn("launch exited 0: no footprint in stats", err)

    def test_missing_java(self):
        with mock.patch.object(subprocess, "Popen", side_effect=FileNotFoundError("missing java")):
            out, err = self.bench("--mem", "good app.apk")
        self.assertIn("FAILED", out)
        self.assertIn("missing java", err)

    def test_timeout(self):
        run = subprocess.run

        def shortened(cmd, *, timeout, **kwargs):
            self.assertGreater(timeout, 0)
            return run(cmd, timeout=0.2 if cmd[-1] == "hung.apk" else timeout, **kwargs)

        with mock.patch.object(subprocess, "run", shortened):
            out, err = self.bench("hung.apk", "good app.apk")
        self.assertIn("timed out", err)
        self.assertIn("cold FAILED", out)
        self.assertIn("(1/1 ok)", out)

    def test_memory_timeout(self):
        wait = threading.Event.wait

        def shortened(event, timeout=None):
            return wait(event, 0.2 if timeout == 120 else timeout)

        with mock.patch.object(threading.Event, "wait", shortened):
            out, err = self.bench("--mem", "hung.apk")
        self.assertIn("no first frame within", err)
        self.assertIn("FAILED", out)


if __name__ == "__main__":
    unittest.main()
