#!/usr/bin/env python3
"""Check the special access round trips in a fresh access-fixture.apk instance with --permissions screen.

Usage: scripts/special-access-check.py PORT [--restored]   (second launch in the same slot)
"""
import socket
import sys

sock = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=20)
stream = sock.makefile("rw")


def command(cmd, expected):
    stream.write(cmd + "\n")
    stream.flush()
    result = stream.readline().strip()
    if expected not in result or result.startswith("error:"):
        sys.exit(f"{cmd} expected {expected!r}, got {result!r}")
    return result


def action(button):
    if button == "back":
        command("back", "ok")
    else:
        command("tap-text " + button, "tapped")
    command("settle 10000 80 100", "settled")


def state(overlay, enabled, returns, resumes, transitions=0):
    command("nodes", f"overlay={overlay} active={enabled} secure={enabled} flag={int(enabled == 'true')} "
            f"manager={enabled} installed=1 returns={returns} resumes={resumes} pip=false transitions={transitions}")


def services():
    action("Services")
    assert "Invalid service" not in command("nodes", "Downloaded apps")
    action("Guide reader")
    action("Use Guide reader")


def leave():
    action("back")
    action("back")


if sys.argv[2:] == ["--restored"]:
    state("true", "true", 0, 1)
    print("Both choices survived relaunch.")
    sys.exit(0)

state("false", "false", 0, 1)
action("Overlay")
command("stack", "Guide=stopped")
action("Guide demo")
action("Allow display over other apps")
leave()
state("true", "false", 1, 2)
services()
command("nodes", "full control")
action("Don’t allow")
leave()
state("true", "false", 2, 3)
services()
action("Allow")
command("screenreader on", "touchExploration=true")
command("screenreader off", "touchExploration=false")
leave()
state("true", "true", 3, 4)
services()
leave()
state("true", "false", 4, 5)
action("With guide")
command("stack", "Guide=paused")
command("windows", "411x231 .Guide{paused}")
action("Guide demo")
action("Allow display over other apps")
leave()
state("false", "false", 4, 6, 2)
command("windows", "822x1782 focused .Guide{resumed}")
action("Camera")
command("permission", "waiting: CAMERA")
command("tap 80 240", "ok")
command("settle 10000 80 100", "settled")
command("permission", "waiting: CAMERA")
action("back")
command("nodes", "Camera result 7 = -1")
action("Camera")
command("process-death", "ok")
command("settle 10000 80 100", "settled")
command("permission", "waiting: CAMERA")
action("Allow")
command("nodes", "Camera result 7 = 0")
command("permission", "waiting: none; granted: CAMERA")
command("permission reset", "ok")
action("Ask and finish")
command("permission", "waiting: CAMERA")
command("permission deny", "ok")
action("Guide on leave")
command("home", "ok")
command("resume", "ok")
command("settle 10000 80 100", "settled")
command("nodes", "pip=false transitions=0")
# `home` and `resume` in one turn of the main loop, from two connections: the request made on leaving is gone by then too.
other = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=20).makefile("rw")
together = 0
for _ in range(20):
    action("Guide on leave")
    stream.write("home\n")
    other.write("resume\n")
    stream.flush()
    other.flush()
    left, back = stream.readline().strip(), other.readline().strip()
    if left != "ok":
        sys.exit(f"home expected 'ok', got {left!r}")
    if back != "ok":
        command("resume", "ok")  # it came first
    command("settle 10000 80 100", "settled")
    command("nodes", "pip=false transitions=0")
    together += back == "ok"
    if together == 3:
        break
if not together:
    sys.exit("resume never came after home")
action("Overlay")
command("stack", "Guide=stopped")
action("back")
action("With guide")
for change in ("recreate", "process-death"):
    command(change, "ok")
    command("settle 10000 80 100", "settled")
    command("stack", "Guide=paused")
    command("windows", "411x231 .Guide{paused}")
action("Guide demo")
action("Allow display over other apps")
leave()
command("nodes", "pip=false transitions=2")
command("windows", "822x1782 focused .Guide{resumed}")
services()
action("Allow")
leave()
command("nodes", "overlay=true active=true secure=true flag=1")
print("Special access, PiP guide and on-screen permission checks passed.")
