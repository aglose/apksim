#!/usr/bin/env python3
"""Mac: independent APK launches share one menu and stay out of focus. Run with no other canvas open."""
import json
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
for key in ("APKSIM_OWNER", "APKSIM_CANVAS_PREVIEW", "APKSIM_WINDOW", "APKSIM_HOME", "T3CODE_THREAD_ID"):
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
    return p, log


def ready(p, log, frames=1):
    def started():
        text = log.read_text()
        if p.poll() is not None:
            raise AssertionError(text)
        return text

    text = wait_for(started, lambda s: s.count("[apksim] first-frame") >= frames, timeout=90)
    return int(re.findall(r"\[apksim\] control port (\d+)", text)[-1])


def arguments(p):
    return subprocess.check_output(["ps", "-ww", "-o", "command=", "-p", str(p.pid)], text=True)


def menu(ports):
    def settled(states):
        return (sum(f"canvas menu ({len(ports)})" in s for s in states.values()) == 1
                and sum("canvas member" in s for s in states.values()) == len(ports) - 1)

    states = wait_for(lambda: {port: command(port, "window") for port in ports}, settled)
    assert all(s.startswith("hidden, not active,") for s in states.values()), states
    print(states)
    return next(port for port, s in states.items() if "canvas menu" in s)


children = []
with tempfile.TemporaryDirectory(dir=ROOT / "work") as tmp:
    out = Path(tmp)
    helper = out / "canvas-preview-check"
    subprocess.run(["clang", "-fobjc-arc", "-Wall", "-framework", "Cocoa", "-framework", "Accelerate",
                    "-framework", "IOSurface", ROOT / "scripts/canvas-preview-check.m", "-o", helper], check=True)
    subprocess.run([helper], check=True, timeout=30)
    try:
        # A launch from an agent: the row names its harness, agent, session and model, and closes it.
        project = out / "agent/projects/-src-shop"
        project.mkdir(parents=True)
        (project / "session-01234567.jsonl").write_text(
            '{"type":"custom-title","customTitle":"Fix the cart"}\n{"type":"assistant","message":{"model":"model-a"}}\n')
        host = subprocess.Popen([helper, "--menu"], stdout=subprocess.PIPE, text=True)
        children.append(host)
        assert host.stdout.readline() == "ready\n", "another canvas is open"
        closed, log = launch("closed", T3CODE_THREAD_ID="thread-87654321", CLAUDECODE="1", CODEX_THREAD_ID="",
                             CODEX_SESSION_ID="", CLAUDE_CODE_SESSION_ID="session-01234567", CLAUDE_CONFIG_DIR=str(out / "agent"))
        row = json.loads(host.stdout.readline())
        assert row["owner"] == "T3 Code / Claude Code #87654321", row
        assert [row[k] for k in ("harness", "agent", "session", "model")] == [
            "T3 Code", "Claude Code", "Fix the cart", "model-a"], row
        assert host.wait(timeout=120) == 0
        assert closed.wait(timeout=30) == 0 and "[apksim] exit 0: the window was closed" in log.read_text(), log.read_text()
        # Start all three before waiting for any of them. Either survivor can win the second election.
        args = ["--camera", "fake", "--permissions", "ask"]
        runs = [launch("first", *args, CODEX_THREAD_ID="sample-12345678", T3CODE_THREAD_ID="thread-87654321"),
                launch("second", *args, APKSIM_OWNER="Second run", APKSIM_CANVAS_PREVIEW="0"),
                launch("third", *args, APKSIM_CANVAS_PREVIEW="1", CLAUDECODE="1", CODEX_THREAD_ID="", CODEX_SESSION_ID="",
                       CLAUDE_CODE_SESSION_ID="session-01234567")]
        a, b, c = [ready(*run) for run in runs]
        assert "-Dapksim.agentSession=session-01234567 " in arguments(runs[2][0])
        live = dict(zip((a, b, c), runs))
        host = menu(live)
        assert "preview local" in command(a, "window")
        assert "preview off" in command(b, "window")
        assert "preview shared" in command(c, "window")
        listing = subprocess.check_output([sys.executable, ROOT / "scripts/ctl.py", "list"], env=env, text=True)
        for port, owner in [(a, "T3 Code / Codex #87654321"), (b, "Second run"), (c, "Claude Code #01234567")]:
            assert any(f"port {port} " in row and f"[{owner}]" in row for row in listing.splitlines()), owner
        shot = out / "hidden.ppm"
        assert command(b, f"wshot {shot}") == "ok"
        pixels = shot.read_bytes().split(b"\n", 3)[3]
        assert len(pixels) > 10000 and len(set(pixels[::113])) > 8
        member = next(p for p in live if p != host)
        command(member, "permission revoke CAMERA")
        command(member, "open apksim://camera")
        wait_for(lambda: command(host, "window"), lambda s: "needs input" in s)
        menu(live)
        first, _ = live.pop(host)
        first.kill()  # no orderly departure message
        first.wait(timeout=10)
        host = menu(live)
        wait_for(lambda: command(host, "window"), lambda s: "needs input" in s)
        assert command(member, "permission deny") == "ok"
        wait_for(lambda: command(host, "window"), lambda s: "needs input" not in s)
        # An app restarting its process while parked must stay parked.
        command(member, "open apksim://exit?kind=restart")
        assert ready(*live[member], frames=2) == member
        host = menu(live)
        peer = next(p for p in live if p != host)
        child, _ = live.pop(peer)
        # Graceful departure of a peer must also remove its row.
        command(peer, "quit")
        child.wait(timeout=10)
        menu(live)
        for mode, expect in [("--headless", "headless"), ("--window", "hidden, not active,")]:
            args = [mode] if mode == "--headless" else [mode, "hidden"]
            child, log = launch(mode, *args, CLAUDECODE="1", CLAUDE_CODE_SESSION_ID="session-01234567",
                                CODEX_THREAD_ID="", CODEX_SESSION_ID="")
            port = ready(child, log)
            state = command(port, "window")
            assert state.startswith(expect) and "canvas" not in state, state
            # Without a row, the app doesn't get the agent's session.
            assert "-Dapksim.agentSession= -Dapksim.agentHome= " in arguments(child)
            menu(live)
            command(port, "quit")
            child.wait(timeout=10)
        command(host, "quit")
        live[host][0].wait(timeout=10)
    finally:
        for child in children:
            if child.poll() is None:
                child.kill()
            child.wait()
