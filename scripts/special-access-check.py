#!/usr/bin/env python3
"""Check the special access round trips in a fresh access-fixture.apk instance with --permissions screen.

Usage: scripts/special-access-check.py PORT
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
action("back")
command("nodes", "Camera result 7 = -1")
action("Camera")
command("process-death", "ok")
command("settle 10000 80 100", "settled")
command("permission", "waiting: CAMERA")
action("Allow")
command("nodes", "Camera result 7 = 0")
command("permission", "waiting: none; granted: CAMERA")
print("Special access, PiP guide and on-screen permission checks passed.")
