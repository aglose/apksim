#!/usr/bin/env python3
"""Mac: independent APK launches share one menu and stay out of focus. Run with no other canvas open."""
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
APK = Path(sys.argv[1]).resolve()
env = dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_PIN="1")
for key in ("APKSIM_OWNER", "APKSIM_WINDOW", "APKSIM_HOME", "T3CODE_THREAD_ID"):
    env.pop(key, None)


def wait_for(read, accept, timeout=30):
    deadline = time.monotonic() + timeout
    while True:
        value = read()
        if accept(value):
            return value
        if time.monotonic() > deadline:
            raise AssertionError(f"timed out, last answer {value!r}")
        time.sleep(.1)


def command(port, line):
    with socket.create_connection(("127.0.0.1", port), timeout=30) as conn:
        conn.sendall((line + "\n").encode())
        return conn.makefile().readline().strip()


def launch(name, *args, **labels):
    log = out / (name + ".log")
    with log.open("w") as stream:
        p = subprocess.Popen([ROOT / "apksim", "--no-defaults", "--control", "auto", *args, APK],
                             env=dict(env, **labels), stdout=stream, stderr=stream)
    children.append(p)

    def started():
        text = log.read_text()
        if p.poll() is not None:
            raise AssertionError(text)
        return text

    text = wait_for(started, lambda s: "first-frame" in s)
    port = int(re.search(r"\[apksim\] control port (\d+)", text)[1])
    return p, port


def parked(port, role):
    state = wait_for(lambda: command(port, "window"), lambda s: role in s)
    assert state.startswith("hidden, not active,"), state
    print(state)


children = []
with tempfile.TemporaryDirectory(dir=ROOT / "work") as tmp:
    out = Path(tmp)
    try:
        first, a = launch("first", CODEX_THREAD_ID="sample-12345678", T3CODE_THREAD_ID="thread-87654321")
        parked(a, "canvas menu (1)")
        second, b = launch("second", APKSIM_OWNER="Second run")
        parked(b, "canvas member")
        parked(a, "canvas menu (2)")
        listing = subprocess.check_output([sys.executable, ROOT / "scripts/ctl.py", "list"], env=env, text=True)
        for port, owner in [(a, "T3 Code / Codex #87654321"), (b, "Second run")]:
            assert any(f"port {port} " in row and f"[{owner}]" in row for row in listing.splitlines()), owner
        shot = out / "hidden.ppm"
        assert command(b, f"wshot {shot}") == "ok"
        pixels = shot.read_bytes().split(b"\n", 3)[3]
        assert len(pixels) > 10000 and len(set(pixels[::113])) > 8
        parked(b, "canvas member")
        first.kill()  # no orderly departure message
        first.wait(timeout=10)
        parked(b, "canvas menu (1)")
        for mode, expect in [("--headless", "headless"), ("--window", "hidden, not active,")]:
            args = [mode] if mode == "--headless" else [mode, "hidden"]
            child, port = launch(mode, *args)
            state = command(port, "window")
            assert state.startswith(expect) and "canvas" not in state, state
            parked(b, "canvas menu (1)")
            command(port, "quit")
            child.wait(timeout=10)
        command(b, "quit")
        second.wait(timeout=10)
    finally:
        for child in children:
            if child.poll() is None:
                child.kill()
            child.wait()
