#!/usr/bin/env python3
"""Exercise the headless shell through the public launcher and each app's controls, without forwarding IPC here.
Usage: python3 scripts/headless-os-check.py APP_DEBUG.apk PEER_DEBUG.apk [RESULT_FIXTURE.apk]
APKSIM names another launcher (the Linux image's, scripts/ci-smoke.sh).
"""
import os
from pathlib import Path
import re
import select
import signal
import socket
import subprocess
import sys
import time
from tempfile import TemporaryFile

from throughput import private_mb

ROOT = Path(__file__).resolve().parents[1]


def ctl(port, command):
    with socket.create_connection(("127.0.0.1", port), timeout=15) as sock:
        sock.sendall((command + "\n").encode())
        with sock.makefile() as stream:
            line = stream.readline()
    if command != "quit" and (not line or line.startswith("error:")):
        raise RuntimeError(f"{command}: {line!r}")
    reply = line.strip()  # an empty nodes line is normal before the peer's first activity
    if command.startswith("tap-text ") and not reply.startswith("tapped"):
        raise RuntimeError(f"{command}: {reply}")
    return reply


def wait_for(port, *parts, cmd="nodes"):
    end = time.monotonic() + 12
    while True:
        reply = ctl(port, cmd)
        if all(part in reply for part in parts):
            return reply
        if time.monotonic() >= end:
            raise RuntimeError(f"missing {parts} in {reply[:2000]}")
        time.sleep(.025)


def stats(port):
    return {k: int(v) for k, v in re.findall(r"(pid|footprintMb|frames|heapUsedMb)=(-?\d+)", ctl(port, "stats"))}


def run(proc, three):
    def event(pattern):
        if not select.select([proc.stdout], [], [], 15)[0]:
            raise RuntimeError(f"no {pattern}")
        line = proc.stdout.readline().decode().strip()
        m = re.fullmatch(r"\[os\] " + pattern, line)
        if not m:
            raise RuntimeError(f"expected {pattern}, got {line!r}")
        return m

    def memory(stage):
        print(f"{stage}: coordinator private {private_mb(proc.pid):.1f} MiB, app {stats(app)}, peer {stats(peer) if peer else 'absent'}",
              flush=True)

    app = int(event(r"app control port (\d+)")[1])
    peer = None
    ctl(app, "settle")
    ctl(app, "open apksim://crossapp")
    ctl(app, "settle")
    wait_for(app, "peer installed: yes, at the app's start: yes")
    ctl(app, "tap-text Bind a private one")
    wait_for(app, "private service: refused")
    if select.select([proc.stdout], [], [], .1)[0]:
        raise RuntimeError("the peer started before an exported component was requested")
    memory("before bind")

    start = time.monotonic()
    ctl(app, "tap-text Bind the service")
    peer = int(event(r"peer control port (\d+)")[1])
    wait_for(app, "service: connected to .PeerService")
    peer_pid = stats(peer)["pid"]
    print(f"first tap to observed connection {(time.monotonic() - start)*1000:.0f} ms")
    if ctl(peer, "activity") != "none" or stats(peer)["frames"] != 0:
        raise RuntimeError("the service started a screen")
    memory("bound")
    ctl(app, "tap-text Call the service")
    screen = wait_for(app, "calls: add 13=true, hello test app from dev.apksim.peer, echo same=true",
                      "callback: 2 from dev.apksim.peer on a binder thread",
                      "files: note from dev.apksim.peer, peer read: Hello from the test app, copies too",
                      "latency: 10000 calls")
    latency = re.search(r"latency: 10000 calls, ([0-9.]+) us each", screen)
    if not latency or "WRONG SUM" in screen:
        raise RuntimeError("bad AIDL result")
    print(latency[0])
    memory("after calls")
    ctl(app, "tap-text Unbind")
    wait_for(app, "service: unbound")

    for _ in range(2):
        ctl(app, "drag 411 1500 411 300")
        ctl(app, "settle")
    ctl(app, "tap-text Use its provider")
    wait_for(app, "type vnd.android.cursor.dir/vnd.dev.apksim.note, inserted 2, updated 1",
             "1:first note:0.5 2:edited by the test app:1.0, deleted 1, left 1",
             "who: uid dev.apksim.composeapp, package dev.apksim.composeapp, other true",
             "provider file: a file from the peer's provider", "private provider: refused")
    ctl(app, "drag 411 1500 411 300")
    ctl(app, "settle")
    ctl(app, "tap-text Ping the peer")
    wait_for(app, "pong 2 from dev.apksim.peer (sent by dev.apksim.composeapp), peer read: shared by the test app, not granted: refused")
    if stats(peer)["frames"]:
        raise RuntimeError("background IPC drew a frame")
    memory("after provider and broadcast")

    for _ in range(2):
        ctl(app, "drag 411 300 411 1500")
        ctl(app, "settle")
    for button in ("Answer", "Decline"):
        ctl(app, "tap-text Ask uniquely")
        text = wait_for(peer, "question: six times seven?", "token: ask-")
        token = re.search(r"token: (ask-[0-9-]+)", text)[1]
        wait_for(app, "hidden=home", cmd="sysbars")
        if stats(peer)["pid"] != peer_pid:
            raise RuntimeError("the peer was replaced on activation")
        ctl(peer, f"tap-text {button}")
        wait_for(app, "hidden=none", cmd="sysbars")
        want = f"ok, {token} from dev.apksim.peer" if button == "Answer" else "cancelled"
        wait_for(app, f"answer: {want}", 'callbacks: 1"', f"asked: {token}")
        ctl(app, "settle")
        wait_for(app, 'callbacks: 1"')
    memory("after activity results")

    start = time.monotonic()
    ctl(app, "tap-text Bind the service")
    wait_for(app, "service: connected to .PeerService")
    print(f"tap to observed rebind {(time.monotonic() - start)*1000:.0f} ms")
    ctl(app, "tap-text Ask the peer")
    wait_for(peer, "question: six times seven?")
    wait_for(app, "hidden=home", cmd="sysbars")
    if three:
        # A is waiting on B, which is waiting on C. Killing C must only cancel the inner request.
        start = time.monotonic()
        ctl(peer, "tap-text Ask third app")
        third = int(event(r"peer2 control port (\d+)")[1])
        wait_for(third, "dev.apksim.resultfixture.Client", cmd="activity")
        print(f"third app tap to activity {(time.monotonic() - start)*1000:.0f} ms")
        wait_for(peer, "hidden=home", cmd="sysbars")
        memory("nested request")
        child = stats(third)
        print(f"third {child}")
        if sys.platform == "linux":  # the image has no ps
            parent = Path(f"/proc/{child['pid']}/stat").read_text().rsplit(")", 1)[1].split()[1]
        else:
            parent = subprocess.check_output(["ps", "-o", "ppid=", "-p", str(child["pid"])])
        if child["pid"] <= 1 or int(parent) != proc.pid:
            raise RuntimeError("third app is not our child")
        os.kill(child["pid"], signal.SIGKILL)
        event("peer2 exited -9")
        wait_for(peer, "hidden=none", cmd="sysbars")
        wait_for(peer, "nested: cancelled", "question: six times seven?")
        if "hidden=home" not in ctl(app, "sysbars") or stats(peer)["pid"] != peer_pid:
            raise RuntimeError("the third app's death disturbed the outer request")
        ctl(peer, "tap-text Answer")
        wait_for(app, "hidden=none", cmd="sysbars")
        wait_for(app, "answer: ok, 42 from dev.apksim.peer", 'callbacks: 1"', "service: connected to .PeerService")
        ctl(app, "tap-text Ask the peer")
        wait_for(peer, "question: six times seven?")
        wait_for(app, "hidden=home", cmd="sysbars")
    ctl(peer, "quit")
    event("peer exited 0")
    wait_for(app, "hidden=none", cmd="sysbars")
    wait_for(app, "answer: cancelled", 'callbacks: 1"', "asked: none", "service: disconnected, binding died", "peer died: yes")
    ctl(app, "tap-text Unbind")
    wait_for(app, "service: unbound")
    ctl(app, "tap-text Bind the service")
    peer = int(event(r"peer control port (\d+)")[1])
    wait_for(app, "service: connected to .PeerService")
    ctl(app, "quit")
    if proc.wait(timeout=10):
        raise RuntimeError("shell failed")
    try:
        with socket.create_connection(("127.0.0.1", peer), timeout=1):
            raise RuntimeError("the peer outlived the session")
    except ConnectionRefusedError:
        pass


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    command = [os.environ.get("APKSIM", ROOT / "apksim"), "os", "--headless", *sys.argv[1:]]
    with TemporaryFile() as log, subprocess.Popen(command, stdout=subprocess.PIPE, stderr=log,
                                                  bufsize=0, stdin=subprocess.DEVNULL) as proc:
        try:
            run(proc, len(sys.argv) == 4)
        except Exception:
            log.seek(max(0, log.tell() - 4000))
            print(log.read().decode(errors="replace"), file=sys.stderr)
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=12)
        log.seek(0)
        warnings = 0
        for line in log:
            if b"CloseGuardException" in line:
                warnings += 1
                if line.startswith(b"[peer] "):
                    raise RuntimeError("the receiving app leaked a closeable object")
        print(f"headless-os-check: passed ({warnings} CloseGuard warnings)")
