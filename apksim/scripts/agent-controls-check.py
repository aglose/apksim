#!/usr/bin/env python3
"""Two control clients on the phone test app, headless or in a window. Usage: agent-controls-check.py PORT"""
import json
import re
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

    def close():
        f.close()
        s.close()

    send.close = close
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
# A human can interrupt ongoing typing and the tap queued after it. Verify on a
# real editor that no remaining key or tap reaches the app after the handoff.
a("tap-text Trips")
until(a, "nodes", "Trip note")
a("tap-text Trip note")
assert a("settle 10000").startswith("settled")
old = a("claim").split()[1]
assert a("type " + "x" * 200) == "ok"
assert a("tap 130 1690") == "ok"  # Home
until(b, "nodes", "xxxx")
assert b("claim human") == "ok"
assert b("claim source") == "owned" and a("claim status") == "busy"
assert a("claim --force").startswith("error:") and a("claim human").startswith("error:")
assert a("checked tap 130 1690").startswith("failed error:")
assert b("settle 10000").startswith("settled")
note = a("nodes")
assert "Trip note" in note and "xxxx" in note and "x" * 200 not in note
assert b("claim release") == "ok" and b("claim source") == "free"
assert a("claim use " + old).startswith("error:") and a("tap 130 1690").startswith("error:")
assert b("tap 130 1690") == "ok"
until(b, "nodes", "FAB clicks: 0")
assert a("claim").startswith("ok ") and a("claim release") == "ok"
# Disconnect without any intervening command (even a status poll).
tab = client()
assert tab("claim human") == "ok"
tab.close()
until(b, "claim source", "free")
# Dropping a human connection releases it and discards any remaining gesture.
tab = client()
assert tab("claim human") == "ok"
assert tab("drag 100 700 100 750 2000") == "ok"
assert tab("tap 733 1533") == "ok"
tab.close()
until(b, "claim source", "free")
assert b("settle 10000").startswith("settled") and "FAB clicks: 0" in b("nodes")
# Wait for the app to receive the second finger, then check that it sees
# CANCEL and no new DOWN from the tap that was queued behind the pinch.
assert a("open apksim://touches").startswith("opening")
until(b, "nodes", "touch pad")
assert a("pinch 400 700 100 300 5000") == "ok"
assert a("tap 733 1533") == "ok"
until(b, "nodes", "POINTER_DOWN")
assert b("claim human") == "ok"
assert b("settle 10000").startswith("settled")
events = b("nodes")
assert "CANCEL" in events and "UP " not in events and "; DOWN " not in events, events
assert b("claim release") == "ok"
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
# Either API can dismiss what the other showed (issue 1269).
for show, hide in (("Show input", "Hide input"), ("Show input", "Hide insets"),
                   ("Show insets", "Hide input"), ("Show insets", "Hide insets")):
    a("tap-text " + show)
    until(b, "nodes", "Activity bottom 1140")
    a("tap-text " + hide)
    until(b, "nodes", "Activity bottom 1734")
    until(b, "keyboard", "hidden")
# A field that only loses the focus keeps the keyboard, as on an Android 17 emulator.
for lose in ("Clear focus", "Focus label"):
    a("tap-text Show input")
    until(b, "nodes", "Activity bottom 1140")
    a("tap-text " + lose)
    assert a("settle 10000 300").startswith("settled")
    assert "Activity bottom 1140" in b("nodes") and "showing" in b("keyboard"), lose
win = a("window")
if win.startswith("visible"):
    # A tap on the handle over the keyboard must not reach the app underneath.
    scale = float(re.search(r"([\d.]+) px/pt", win)[1])
    down = re.search(r"lastDown=\S+", b("stats"))[0]
    assert a(f"window click {411 / scale:.2f} {1758 / scale:.2f}") == "ok"
    assert a("settle 10000 300").startswith("settled")
    assert re.search(r"lastDown=\S+", b("stats"))[0] == down
a("bars nav buttons")
assert a("settle 10000 300").startswith("settled")
assert "Activity bottom 1140" in b("nodes")
if win.startswith("visible"):
    # Click Back in the window. A keyboard that covers the bar would eat this click.
    assert a(f"window click {246 / scale:.2f} {1734 / scale:.2f}") == "ok"
else:
    a("keyboard hide")
until(b, "nodes", "Activity bottom 1686")
a("bars nav gesture")
until(b, "nodes", "Activity bottom 1734")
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
# A window that hides the keyboard and opens another at once does not get it back.
a("tap-text Show input")
until(b, "nodes", "Activity bottom 1140")
a("tap-text Hide and open")
until(b, "nodes", "Dialog bottom 1734")
a("tap-text Close editor")
until(b, "nodes", "Activity bottom 1734")
assert a("settle 10000 300").startswith("settled")
until(b, "keyboard", "hidden")
# The window with the keyboard starts refusing it. As on an Android 17 emulator the keyboard stays, Back puts it away and
# the next Back is the activity's. `keyboard hide` and the app's own hide work there too.
a("open apksim://dialogs")
until(b, "nodes", "Behind the dialogs")
a("open apksim://dialogs?ime=1")
until(b, "nodes", "Activity bottom 1734")
for hide in ("tap-text Hide input", "keyboard hide", "back"):
    a("tap-text Accept IME")
    a("tap-text Show input")
    until(b, "nodes", "Activity bottom 1140")
    a("tap-text Refuse IME")
    assert a("settle 10000 300").startswith("settled")
    assert "showing" in b("keyboard")
    a(hide)
    until(b, "keyboard", "hidden")
    until(b, "nodes", "Activity bottom 1734")
a("back")
until(b, "nodes", "Behind the dialogs")
a("back")
until(b, "nodes", "Activity bottom 1734")
# The nodes are there before the window has the focus back, and a show request made meanwhile is ignored.
assert a("settle 10000 300").startswith("settled")
# A new activity without an editor must not inherit the previous one's request.
a("tap-text Show insets")
until(b, "nodes", "Activity bottom 1140")
a("open apksim://dialogs")
until(b, "nodes", "Behind the dialogs")
until(b, "keyboard", "hidden")
# Back in the window that had it, the keyboard returns, and stays: both of its requests are set again.
a("back")
until(b, "nodes", "Activity bottom 1140")
assert a("settle 10000 300").startswith("settled")
assert "showing" in b("keyboard")
a("tap-text Hide input")
until(b, "nodes", "Activity bottom 1734")
a("keyboard soft off")
a("network failures clear")
a("restart")
print("agent controls: independent readers, lease takeover, cursor and events passed")
