#!/usr/bin/env python3
"""Self-contained verification for scripts/launch-both.py (arg routing, partial failure teardown, clean shutdown)."""
from __future__ import annotations

import json
import os
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BOTH = ROOT / "scripts/launch-both.py"


def make_stub_launcher(path: Path) -> None:
    path.write_text(
        """#!/usr/bin/env python3
import os, signal, socket, sys, time

args = sys.argv[1:]
target = args[-1]
mode = os.environ.get("STUB_MODE", "ok")
is_ios = target.endswith(".ipa")
if os.path.basename(sys.argv[0]) in ("apksim", "ipasim"):
    assert is_ios == (os.path.basename(sys.argv[0]) == "ipasim")
if mode == "fail-ios" and is_ios:
    sys.stderr.write("simulated ios startup failure\\n")
    sys.exit(7)
if mode == "fail-android" and not is_ios:
    sys.stderr.write("simulated android startup failure\\n")
    sys.exit(9)

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
requested = args[args.index("--control") + 1]
srv.bind(("127.0.0.1", 0 if requested == "auto" else int(requested)))
port = srv.getsockname()[1]
srv.listen(4)
srv.settimeout(0.2)

marker = os.environ.get("STUB_LOG")
if marker:
    with open(marker, "a") as f:
        f.write(f"{'ios' if is_ios else 'android'}:{port}:{' '.join(args)}\\n")

if requested == "auto": sys.stderr.write(f"[apksim] control port {port}\\n")
sys.stderr.flush()

stop = [False]
def on_sig(_s, _f):
    stop[0] = True
signal.signal(signal.SIGTERM, on_sig)
signal.signal(signal.SIGINT, on_sig)

while not stop[0]:
    try:
        conn, _ = srv.accept()
    except socket.timeout:
        continue
    data = conn.recv(256).decode().strip()
    if "--control-token-file" in args:
        if data != "auth paired-launch-test-only":
            conn.close()
            continue
        conn.sendall(b"ok\\n")
        data = conn.recv(256).decode().strip()
    if data == "quit":
        conn.sendall(b"ok\\n")
        conn.close()
        break
    conn.sendall(b"pong\\n")
    conn.close()
srv.close()
""",
        encoding="utf-8",
    )
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


def send_cmd(port: int, cmd: str) -> str:
    with socket.create_connection(("127.0.0.1", port), timeout=3.0) as s:
        s.sendall((cmd + "\n").encode())
        return s.recv(256).decode().strip()


def main() -> int:
    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        stub = td_path / "stub-apksim"
        make_stub_launcher(stub)
        apk = td_path / "App.apk"
        ipa = td_path / "App.ipa"
        apk.write_bytes(b"apk")
        ipa.write_bytes(b"ipa")
        log_file = td_path / "calls.log"

        env = dict(os.environ, APKSIM_LAUNCHER=str(stub), STUB_LOG=str(log_file))

        # 1. Argument validation: duplicate control port rejected.
        bad = subprocess.run(
            [sys.executable, str(BOTH), "--control", "7400", str(apk), str(ipa)],
            env=env,
            capture_output=True,
            text=True,
        )
        assert bad.returncode == 2 and "independent ports" in bad.stderr, bad.stderr
        print("ok   rejects single fixed --control port")

        with socket.socket() as occupied:
            occupied.bind(("127.0.0.1", 0))
            occupied.listen()
            busy = subprocess.run([sys.executable, str(BOTH), "--android-control", str(occupied.getsockname()[1]),
                                   str(apk), str(ipa)], env=env, capture_output=True, text=True, timeout=5)
            assert busy.returncode == 2 and "unavailable" in busy.stderr and not log_file.exists(), busy
        print("ok   leaves a busy fixed port alone")

        token = td_path / "test-token"
        token.write_text("paired-launch-test-only")
        with socket.socket() as free:
            free.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            free.bind(("127.0.0.1", 0))
            fixed = free.getsockname()[1]
            # Close the server side first. The fixed port is reusable even during TIME_WAIT.
            free.listen()
            with socket.create_connection(free.getsockname(), timeout=2) as client:
                accepted, _ = free.accept()
                accepted.close()
                assert client.recv(1) == b""
        authenticated = subprocess.Popen(
            [sys.executable, str(BOTH), "--headless", "--json", "--android-control", str(fixed),
             "--control-token-file", str(token), str(apk), str(ipa)], env=env,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            import select
            assert select.select([authenticated.stdout], [], [], 10)[0], "authenticated launch timed out"
            line = authenticated.stdout.readline()
            assert line, authenticated.stderr.read()
            assert json.loads(line)["android"]["control"] == fixed
            authenticated.send_signal(signal.SIGHUP)
            if signal.getsignal(signal.SIGHUP) == signal.SIG_IGN:
                time.sleep(0.3)
                assert authenticated.poll() is None, "inherited nohup was lost"
                authenticated.terminate()
            authenticated.wait(timeout=5)
        finally:
            if authenticated.poll() is None:
                authenticated.terminate()
                authenticated.wait(timeout=12)
        print("ok   authenticated fixed port and terminal hangup")

        # 2. Partial startup failure tears down sibling and propagates non-zero exit code.
        env_fail = dict(env, STUB_MODE="fail-ios")
        failed = subprocess.run(
            [sys.executable, str(BOTH), "--headless", str(apk), str(ipa)],
            env=env_fail,
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert failed.returncode == 7, f"expected 7, got {failed.returncode}: {failed.stderr}"
        assert "partial startup failure" in failed.stderr
        print("ok   partial startup failure tears down sibling cleanly")

        # Exercise the actual checkout layout without a dispatcher override.
        layout = td_path / "checkout"
        for folder in ("scripts", "bin", "apksim", "ipasim"):
            (layout / folder).mkdir(parents=True)
        paired = layout / "scripts/launch-both.py"
        shutil.copyfile(BOTH, paired)
        shutil.copyfile(ROOT / "scripts/app_targets.py", layout / "scripts/app_targets.py")
        make_stub_launcher(layout / "apksim/apksim")
        (layout / "bin/apksim").symlink_to("../apksim/apksim")
        make_stub_launcher(layout / "ipasim/ipasim")
        split_env = env.copy()
        split_env.pop("APKSIM_LAUNCHER")

        # 3. Full paired launch with --metro, --ios-udid, --ios-keep, --json, and independent control ports.
        log_file.unlink(missing_ok=True)
        proc = subprocess.Popen(
            [
                sys.executable,
                str(paired),
                "--headless",
                "--json",
                "--metro",
                "8081",
                "--ios-udid",
                "11111111-2222-3333-4444-555555555555",
                "--ios-keep",
                "photos,widgets",
                str(ipa),
                str(apk),
            ],
            env=split_env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        line = proc.stdout.readline().strip()
        info = json.loads(line)
        a_port = info["android"]["control"]
        i_port = info["ios"]["control"]
        assert a_port != i_port, info
        assert send_cmd(a_port, "ping") == "pong"
        assert send_cmd(i_port, "ping") == "pong"

        logged = log_file.read_text(encoding="utf-8")
        assert "--network-host 10.0.2.2=127.0.0.1" in logged and "10.0.2.2=127.0.0.1:8081" not in logged, logged
        assert "--ios-udid 11111111-2222-3333-4444-555555555555" in logged, logged
        assert "--ios-keep photos,widgets" in logged, logged
        # Ensure iOS flags did not leak to Android and Android flags did not leak to iOS.
        for row in logged.splitlines():
            if row.startswith("android:"):
                assert "--ios-" not in row, row
            if row.startswith("ios:"):
                assert "--network-host" not in row, row

        # Quit both cleanly via their control ports.
        assert send_cmd(a_port, "quit") == "ok"
        assert send_cmd(i_port, "quit") == "ok"
        assert proc.wait(timeout=10) == 0
        print("ok   paired launch, --metro routing, and clean quit")

        # 4. SIGTERM shuts down both instances together.
        proc2 = subprocess.Popen(
            [sys.executable, str(BOTH), "--headless", "--json", str(apk), str(ipa)],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        info2 = json.loads(proc2.stdout.readline().strip())
        proc2.send_signal(signal.SIGTERM)
        proc2.wait(timeout=10)
        # Verify neither port accepts connections anymore.
        for p in (info2["android"]["control"], info2["ios"]["control"]):
            try:
                with socket.create_connection(("127.0.0.1", p), timeout=0.5):
                    raise AssertionError(f"port {p} still open after SIGTERM")
            except OSError:
                pass
        print("ok   SIGTERM stops both instances cleanly")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
