#!/usr/bin/env python3
"""Checks scripts/replay-adb.py's plan on a synthetic bundle (no device, no apksim): gestures, keys, text, device
commands, what is skipped and the report's honesty about the network. `python3 scripts/replay-adb-check.py`."""
import importlib.util
import io
import json
import os
import struct
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("replay_adb", os.path.join(HERE, "replay-adb.py"))
ra = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ra)

bad = 0


def check(ok, what):
    global bad
    print(("ok   " if ok else "FAIL ") + what)
    bad += 0 if ok else 1


def utf(s):
    b = s.encode()
    return struct.pack(">H", len(b)) + b


ev = [
    {"t": 1000, "ev": "down", "x": 100, "y": 200, "v": 0},
    {"t": 1050, "ev": "up", "x": 100, "y": 200, "v": 0},
    {"t": 1100, "ev": "down", "x": 100, "y": 200},
    {"t": 1110, "ev": "second-down", "x": 300, "y": 400},
    {"t": 1120, "ev": "second-up", "x": 300, "y": 400},
    {"t": 1130, "ev": "up", "x": 100, "y": 200},
    {"t": 1500, "ev": "down", "x": 400, "y": 1200, "v": 0},
    {"t": 1600, "ev": "move", "x": 400, "y": 900, "v": 0},
    {"t": 1800, "ev": "up", "x": 400, "y": 600, "v": 0},
    {"t": 2000, "ev": "char", "x": 0, "y": 0, "v": 104},
    {"t": 2000, "ev": "char", "x": 0, "y": 0, "v": 105},
    {"t": 2000, "ev": "char", "redacted": True},
    {"t": 2500, "ev": "back", "x": 0, "y": 0, "v": 0},
    {"t": 2600, "cmd": ["rotate", "landscape"]},
    {"t": 2700, "cmd": ["appearance", "dark"]},
    {"t": 2800, "cmd": ["location", "1", "2"]},
    {"t": 2850, "cmd": ["open", "example-qa://home?a=1&b=%2F'x"]},
    {"t": 2900, "ev": "touch2-down", "x": 1, "y": 2, "v": 0},
]
man = {"format": "apksim-flight-recording/1", "package": "dev.example.app",
       "checkpoint": {"device": {"width": 822, "height": 1782, "density": 2.0}}}
state = struct.pack(">i", 1) + utf("dev.example.app.Main") + struct.pack(">i", 5) + b"12345" + struct.pack(">i", -1)
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w") as z:
    z.writestr("manifest.json", json.dumps(man))
    z.writestr("input.jsonl", "\n".join(json.dumps(e) for e in ev))
    z.writestr("checkpoint/state.bin", state)
p = ra.Plan(zipfile.ZipFile(buf))
check(not any("no finger-up" in s for s in p.skipped) and sum("two-finger" in s for s in p.skipped) >= 2,
      "a nested contact skips the entire gesture, leaving the following swipe intact")
kinds = [(s[1], s[2]) for s in p.steps]


def planned(events, **options):
    """The steps for these events alone."""
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("manifest.json", json.dumps(man))
        z.writestr("input.jsonl", "\n".join(json.dumps(e) for e in events))
        z.writestr("checkpoint/state.bin", state)
    return [(s[1], s[2]) for s in ra.Plan(zipfile.ZipFile(b), **options).steps]


# A flick of 120 ms and a press of 60 ms that went out late, after a stall: `at` is the time each touch carried.
late = [{"t": 3000, "ev": "down", "x": 400, "y": 1200, "at": 2950},
        {"t": 3001, "ev": "move", "x": 400, "y": 600, "at": 3070, "history": [[2990, 400, 1000], [3030, 400, 800]]},
        {"t": 3008, "ev": "up", "x": 400, "y": 600, "at": 3070}]
check(planned(late) == [("swipe", (400, 1200, 400, 600, 120))], "a flick merged in a stall is a swipe of the time it took")
check(planned([{"t": 3000, "ev": "down", "x": 1, "y": 2, "at": 2950}, {"t": 3900, "ev": "up", "x": 1, "y": 2, "at": 3010}])
      == [("tap", (1, 2))], "a tap that waited in a stall is a tap")
check(p.stack == [{"class": "dev.example.app.Main", "intent": 5, "state": -1}], "state.bin read")
check(kinds[0] == ("tap", (100, 200)), "short press is a tap")
check(kinds[1][0] == "swipe" and kinds[1][1] == (400, 1200, 400, 600, 300), "drag is one swipe with its duration")
check(kinds[2] == ("text", "hix"), "characters join; a redacted one is x")
check(kinds[3] == ("key", 4), "back is keyevent 4")
check(kinds[4] == ("rotate", 1), "rotate")
check(kinds[5] == ("shell", "cmd uimode night yes"), "appearance")


def opened(filters):
    """The `open` step run by a shell whose `am` resolves as an app with these filters: (its calls' categories, output)."""
    am = """am() { echo "$*" >&3; case "$filters:$*" in
  both:*|default:"start -a android.intent.action.VIEW -p "*) echo "Starting: Intent { act=android.intent.action.VIEW }";;
  *) echo "Error: Activity not started, unable to resolve Intent { act=android.intent.action.VIEW }" >&2; return 1;; esac; }
"""
    with tempfile.TemporaryFile("w+") as calls:
        r = subprocess.run(["sh", "-c", "exec 3>&%d; filters=%s; %s%s" % (calls.fileno(), filters, am, kinds[6][1])],
                           capture_output=True, text=True, pass_fds=[calls.fileno()])
        calls.seek(0)
        lines = calls.read().splitlines()
    tail = " -p dev.example.app -d example-qa://home?a=1&b=%2F'x"
    view = "start -a android.intent.action.VIEW"
    return [{view + " -c android.intent.category.BROWSABLE" + tail: "browser", view + tail: "plain"}.get(c, c) for c in lines], r.stdout + r.stderr


check(opened("both")[0] == ["browser"], "open is a browser's intent where a filter takes it")
calls, out = opened("default")
check(calls == ["browser", "plain"] and "Error" not in out, "a link whose filter has DEFAULT alone is then a plain VIEW (issue 1046)")
calls, out = opened("none")
check(calls == ["browser", "plain"] and out.startswith("Error"), "a link nothing takes still reports am's error")
check(any("location" in s for s in p.skipped) and any("two-finger" in s for s in p.skipped), "unsupported input is listed")
check(any("network: live" in n for n in p.notes), "report says the network was live")
check(ra.parse_properties("global/a=b\\=c\n\\!system/x=\n") == {"global/a": "b=c", "!system/x": ""}, "settings.properties")
import tarfile
tb = io.BytesIO()
with tarfile.open(fileobj=tb, mode="w") as t:
    ti = tarfile.TarInfo("files/a")
    ti.size = 3
    t.addfile(ti, io.BytesIO(b"abc"))
good = tb.getvalue()
check(ra.valid_tar(good), "a whole tar is a backup")
check(not ra.valid_tar(good[:700]) and not ra.valid_tar(b"run-as: package not debuggable\n"), "a cut tar or diagnostics are not")
sys.exit(1 if bad else 0)
