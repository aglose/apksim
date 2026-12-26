#!/usr/bin/env python3
"""Two control clients on the headless test app. Usage: agent-controls-check.py PORT"""
import json
import socket
import sys
import time


def client():
    s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=20)
    f = s.makefile("rw")

    def send(cmd):
        f.write(cmd + "\n")
        f.flush()
        line = f.readline()
        assert line, "connection closed during " + cmd
        return line.rstrip("\n")

    return send


def until(send, cmd, text):
    end = time.monotonic() + 10
    while True:
        answer = send(cmd)
        if text in answer:
            return answer
        assert time.monotonic() < end, (cmd, text, answer)
        time.sleep(0.1)


a, b = client(), client()
assert a("claim status") == "free"
assert a("restart").startswith("ok")
assert a("settle 15000").startswith("settled")
before = a("nodes")
assert a("events on") == "ok"
seq = json.loads(b("what-happened"))["next"]
lease = a("claim")
assert lease.startswith("ok ") and b("claim status") == "busy"
assert a("mode cursor on") == b("mode cursor") == "cursor on"
for cmd in ("claim", "tap 733 1533", "type x", "swipe 100 100 100 500", "device tablet", "ui names on",
            "events off", "mode cursor off", "tabshell invalid", "network rule clear", "quit"):
    assert b(cmd).startswith("error: write lease"), cmd
assert b("nodes") == before and b("activity").endswith("MainActivity")
assert "rev" in json.loads(b("ui rev"))
assert b("claim use " + lease.split()[1]) == "ok"
assert b("claim --force").startswith("ok ")
assert a("claim release").startswith("error:") and a("tap 733 1533").startswith("error:")
assert a("claim use " + lease.split()[1]).startswith("error:")
assert b("tap 733 1533") == "ok"
assert b("settle 10000").startswith("settled") and "FAB clicks: 1" in a("nodes")
assert b("mode cursor off") == "cursor off"
assert b("claim release") == "ok"

assert a("home") == "ok" and a("resume") == "ok"
assert a("open apksim://dialogs?toast=1&open=modal").startswith("opening")
until(b, "events", '"kind":"dialog","detail":"shown"')
a("back")
until(b, "events", '"kind":"dialog","detail":"dismissed"')
a("keyboard soft on")
a("keyboard show")
until(b, "events", '"kind":"ime","detail":"shown"')
a("keyboard hide")
until(b, "events", '"kind":"ime","detail":"hidden"')
a("keyboard soft off")
a("open apksim://ble")
until(b, "events", "BLUETOOTH_SCAN")
assert a("permission deny") == "ok"
a("open apksim://unstable?mode=fail")
until(b, "events", '"kind":"network"')
history = json.loads(a(f"what-happened {seq}"))
assert history == json.loads(b(f"events {seq}"))
assert history["missed"] == 0
assert [e["seq"] for e in history["events"]] == list(range(seq + 1, history["next"] + 1))
assert [e["detail"] for e in history["events"] if e["kind"] == "screen"] == ["home", "resume"]
assert any(e["kind"] == "toast" and e["detail"] == "Opening dialogs" for e in history["events"])
assert any(e["kind"] == "activity" and e["detail"].endswith("DialogsActivity") for e in history["events"])
assert not json.loads(a("events " + str(history["next"])))["events"]
assert a("events off") == "ok" and b("events").startswith("error:")
# On the default phone the navigation bar takes 48 px, the software keyboard 642 px.
# Transfer the IME without hiding it, then Back hides it before closing the dialog.
a("open apksim://dialogs?ime=1")
until(b, "nodes", "Activity bottom 1734")
a("keyboard soft on")
a("keyboard show")
until(b, "nodes", "Activity bottom 1140")
a("rotate landscape")
until(b, "nodes", "Activity bottom 411")
until(b, "keyboard", "showing (411 px)")
a("rotate portrait")
until(b, "nodes", "Activity bottom 1140")
until(b, "keyboard", "showing (642 px)")
# A confirmation alert takes keys but leaves the IME with the activity.
a("tap-text Open alert")
until(b, "nodes", "Confirm action")
assert a("settle 10000 300").startswith("settled")
tree = b("nodes tree all")
assert "Activity bottom 1140" in tree, tree
a("tap-text CONFIRM")
until(b, "nodes", "Open editor")
a("tap-text Open editor")
until(b, "nodes", "Dialog bottom 1140")
a("tap-text Close editor")
until(b, "nodes", "Activity bottom 1140")
a("tap-text Open editor")
until(b, "nodes", "Dialog bottom 1140")
a("tap-text Add overlay")
until(b, "nodes", "Editor overlay")
assert a("settle 10000 300").startswith("settled")
assert "Dialog bottom 1140" in b("nodes")
a("back")
until(b, "nodes", "Dialog bottom 1734")
until(b, "keyboard", "hidden")
a("back")
# The activity had the keyboard when the editor opened. Its full height can appear
# briefly on return, before the next keyboard tick restores the IME.
assert a("settle 10000 300").startswith("settled")
tree = b("nodes")
assert "Activity bottom 1140" in tree and "Close editor" not in tree, tree
keyboard = b("keyboard")
assert "showing (642 px)" in keyboard, keyboard
a("back")
assert a("settle 10000 300").startswith("settled")
keyboard = b("keyboard")
assert "hidden" in keyboard, keyboard
until(b, "nodes", "Activity bottom 1734")
a("keyboard soft off")
a("network failures clear")
a("restart")
print("agent controls: independent readers, lease takeover, cursor and events passed")
