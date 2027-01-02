#!/usr/bin/env python3
"""Checks scripts/replay-adb.py's plan on a synthetic bundle (no device, no apksim): gestures, keys, text, device
commands, what is skipped, and live replay against a strict fake adb. `python3 scripts/replay-adb-check.py`."""
import importlib.util
import io
import json
import os
import re
import shlex
import struct
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from contextlib import contextmanager, redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import Mock, patch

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


def planned(events, skipped=None, device=None, **options):
    """The steps for these events alone; SKIPPED is given what was left out. DEVICE: the checkpoint's, for this file's phone."""
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("manifest.json", json.dumps(dict(man, checkpoint={"device": device}) if device else man))
        z.writestr("input.jsonl", "\n".join(json.dumps(e) for e in events))
        z.writestr("checkpoint/state.bin", state)
    plan = ra.Plan(zipfile.ZipFile(b), **options)
    if skipped is not None:
        skipped += plan.skipped
    return [(s[1], s[2]) for s in plan.steps]


# A dry run and a real replay must agree, including for ART recordings from before density was stored.
for fields, dpi in [({"dpi": 420}, 420), ({"density": 2.625}, 420), ({"density": 2, "dpi": 420}, 320),
                    ({"density": 0, "dpi": 420}, 420), ({"dpi": 0}, None), ({}, None)]:
    device = dict(width=1050, height=2100, **fields)
    bundle = io.BytesIO()
    with zipfile.ZipFile(bundle, "w") as z:
        z.writestr("manifest.json", json.dumps(dict(man, checkpoint={"device": device})))
    args = Mock(apk=None, scale_coordinates=False)
    adb = Mock()
    adb.sh.return_value = "package:base.apk"
    resets = []
    with zipfile.ZipFile(bundle) as z:
        plan = ra.Plan(z)
        ra.prepare(adb, plan, z, args, [], [], resets)
    live = [c.args[0] for c in adb.sh.call_args_list if c.args[0].startswith("wm ")]
    expected = ["wm size 1050x2100"] + (["wm density %d" % dpi] if dpi else [])
    check(live == expected and "; ".join(expected) in ra.describe(plan, args)
          and ("density" in resets) == bool(dpi), "replay and dry run agree on density for %s" % fields)


# A flick of 120 ms and a press of 60 ms that went out late, after a stall: `at` is the time each touch carried.
late = [{"t": 3000, "ev": "down", "x": 400, "y": 1200, "at": 2950},
        {"t": 3001, "ev": "move", "x": 400, "y": 600, "at": 3070, "history": [[2990, 400, 1000], [3030, 400, 800]]},
        {"t": 3008, "ev": "up", "x": 400, "y": 600, "at": 3070}]
check(planned(late) == [("swipe", (400, 1200, 400, 600, 120))], "a flick merged in a stall is a swipe of the time it took")
check(planned([{"t": 3000, "ev": "down", "x": 1, "y": 2, "at": 2950}, {"t": 3900, "ev": "up", "x": 1, "y": 2, "at": 3010}])
      == [("tap", (1, 2))], "a tap that waited in a stall is a tap")
# The first finger lifts before the second (pointer ids; an `up`'s v is the last finger's id + 1).
first_up = [{"t": 3000, "ev": "down", "x": 100, "y": 200, "v": 0},
            {"t": 3010, "ev": "second-down", "x": 300, "y": 400, "v": 1},
            {"t": 3020, "ev": "pointer-move", "x": 110, "y": 210, "v": 0},
            {"t": 3020, "ev": "move", "x": 310, "y": 410, "v": 1},
            {"t": 3030, "ev": "pointer-up", "x": 110, "y": 210, "v": 0},
            {"t": 3040, "ev": "move", "x": 320, "y": 420, "v": 1},
            {"t": 3050, "ev": "pointer-down", "x": 120, "y": 220, "v": 0},
            {"t": 3060, "ev": "pointer-up", "x": 120, "y": 220, "v": 0},
            {"t": 3070, "ev": "up", "x": 320, "y": 420, "v": 2},
            {"t": 4000, "ev": "down", "x": 50, "y": 60, "v": 0},
            {"t": 4050, "ev": "up", "x": 50, "y": 60, "v": 0},
            {"t": 5000, "ev": "down", "x": 400, "y": 1200, "v": 0},
            {"t": 5100, "ev": "move", "x": 400, "y": 900, "v": 0},
            {"t": 5300, "ev": "up", "x": 400, "y": 600, "v": 0}]
skipped = []
check(planned(first_up, skipped=skipped) == [("tap", (50, 60)), ("swipe", (400, 1200, 400, 600, 300))]
      and len(skipped) == 1 and "two-finger" in skipped[0],
      "a gesture whose first finger lifts first is skipped whole, and the tap and swipe after it stay")
check(p.stack == [{"class": "dev.example.app.Main", "intent": 5, "state": -1}], "state.bin read")
check(kinds[0] == ("tap", (100, 200)), "short press is a tap")
check(kinds[1][0] == "swipe" and kinds[1][1] == (400, 1200, 400, 600, 300), "drag is one swipe with its duration")
check(kinds[2] == ("text", "hix"), "characters join; a redacted one is x")
check(kinds[3] == ("key", 4), "back is keyevent 4")
check(kinds[4] == ("rotate", 1), "rotate")
check(kinds[5] == ("shell", "cmd uimode night yes"), "appearance")


def turned(words, **device):
    """How the device is turned after each of these `rotate` commands (issue 1847), and what was skipped."""
    left_out = []
    steps = planned([{"t": 3000 + i, "cmd": ["rotate", w] if w else ["rotate"]} for i, w in enumerate(words.split(" "))], left_out, device or None)
    return [a for kind, a in steps if kind == "rotate"], left_out


check(turned("90 180 270 0 right 90") == ([1, 2, 3, 0, 1, 1], []), "rotate 0|90|180|270 is the display's rotation")
check(turned("") == ([1], []), "a bare rotate turns right")
check(turned("45") == ([], ["rotate 45"]), "another number is skipped, and listed")
check(turned("landscape portrait 180 landscape portrait") == ([1, 0, 2, 3, 0], []), "portrait and landscape turn as apksim does")
# `wm size` makes the checkpoint's display the device's upright one, so the turns count from there.
check(turned("90 0 landscape portrait", width=1782, height=822, rotation=1) == ([0, 3, 0, 3], []),
      "a checkpoint of a turned phone")
check(turned("landscape portrait landscape 270 landscape", width=2560, height=1600, rotation=0) == ([0, 1, 0, 3, 0], []),
      "a tablet's landscape is its upright")
check(turned("right portrait landscape 270 portrait landscape", width=454, height=454, rotation=0) == ([1, 1, 1, 3, 3, 3], []),
      "a watch's square one is neither portrait nor landscape")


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
tb = io.BytesIO()
with tarfile.open(fileobj=tb, mode="w") as t:
    ti = tarfile.TarInfo("files/a")
    ti.size = 3
    t.addfile(ti, io.BytesIO(b"abc"))
good = tb.getvalue()
check(ra.valid_tar(good), "a whole tar is a backup")
check(not ra.valid_tar(good[:700]) and not ra.valid_tar(b"run-as: package not debuggable\n"), "a cut tar or diagnostics are not")

# EOF after a complete file full of zeros looks like tar's terminator unless we check where that file ends.
tb = io.BytesIO()
with tarfile.open(fileobj=tb, mode="w") as t:
    ti = tarfile.TarInfo("files/zeros")
    ti.size = 1024
    t.addfile(ti, io.BytesIO(bytes(ti.size)))
    ti = tarfile.TarInfo("empty/")
    ti.type = tarfile.DIRTYPE
    t.addfile(ti)
archive = tb.getvalue()
cut = archive[:1536]
check(ra.valid_tar(archive) and ra.valid_tar(archive[:3072]), "directory members and exactly two end blocks work")
check(not ra.valid_tar(cut) and not ra.valid_tar(cut + bytes(512)), "payload zeros cannot serve as either end block")
check(not ra.valid_tar(archive + b"x" + bytes(1024)), "garbage after the archive is refused")

pkg = man["package"]
data = "/data/data/" + pkg


def replay(folder, *args, slot="full", how="direct", fault=None, build=False, fail_cleanup=False,
           display=False, errors=None):
    """Run the CLI against only the operations below. Failed transfers deliberately print nothing."""
    bundle = folder / "test.apkrec"
    with zipfile.ZipFile(bundle, "w") as z:
        manifest = dict(man, checkpoint={"device": {"fontScale": 1}})
        if display:
            manifest["checkpoint"]["device"].update(width=400, height=600, density=2)
        if build:
            manifest["apkSha256"] = ra.sha256(b"synthetic")
        z.writestr("manifest.json", json.dumps(manifest))
        z.writestr("input.jsonl", '{"ev":"back","t":1}')
        if slot is not None:
            b = io.BytesIO()
            with zipfile.ZipFile(b, "w") as inner:
                inner.writestr("package", pkg)
                if slot == "full":
                    inner.writestr("slot/files/a", "new")
                    inner.writestr("device/sdcard/a", "shared")
                    inner.writestr("device/settings.properties", "system/test=1")
            z.writestr("checkpoint/data.zip", b.getvalue())
    calls = []
    stage = movie = None

    def popen(argv, **kw):
        assert movie and argv == ["adb", "-s", "fake", "shell", "echo $$; exec screenrecord --time-limit 180 " + movie]
        calls.append("record")
        cap = Mock(stdout=io.StringIO("2345\n"))
        cap.poll.return_value = 1 if fault == "record" else None
        cap.wait.return_value = 1 if fault == "record" else 0
        if errors and errors.get("client") == "stuck":
            cap.wait.side_effect = subprocess.TimeoutExpired(argv, 10)
            cap.kill.side_effect = OSError("cannot stop client")
        return cap

    def run(argv, **kw):
        nonlocal stage, movie
        assert argv[:3] == ["adb", "-s", "fake"], argv
        cmd, *tail = argv[3:]
        line = " ".join(tail)

        def result(op, out=b"", status=0, err=b""):
            calls.append(op)
            error = (errors or {}).get(op)
            if error == "timeout":
                raise subprocess.TimeoutExpired(argv, 300)
            if error == "unavailable":
                raise FileNotFoundError("adb unavailable")
            if error == "disconnect":
                status, out, err = 1, b"private partial output", b"device offline"
            if error == "race":
                (folder / "log").write_bytes(b"prior")
            if fail_cleanup and op in ("cleanup", "remove movie"):
                status = 1
            return subprocess.CompletedProcess(argv, 1 if fault == op else status, out, err)

        if cmd == "get-state":
            return result("state", b"device")
        if cmd == "install" and tail == ["-r", str(folder / "test.apk")]:
            return result("install")
        if cmd == "pull" and tail[0] == "/base.apk":
            if fault != "unavailable":
                Path(tail[1]).write_bytes(b"synthetic")
            return result("apk", status=int(fault == "unavailable"))
        if cmd == "pull" and tail[0] == data:
            if fault != "missing":
                target = Path(tail[1]) / pkg
                target.mkdir()
                (target / "old").write_text("o" if fault == "short" else "old")
            return result("backup", b"1 file pulled, 1 skipped" if fault == "skipped" else b"1 file pulled, 0 skipped")
        if cmd == "pull" and movie and tail[0] == movie:
            if fault == "concurrent":
                (folder / "capture.mp4").write_bytes(b"prior")
            Path(tail[1]).write_bytes(b"mov" if fault == "short movie" else b"movie")
            return result("movie")
        if cmd == "logcat" and tail in (["-c"], ["-d"]):
            return result("log" + line, b"log")
        if cmd == "push":
            assert (Path(tail[0]) / ("a" if tail[1] == "/sdcard/" else "files/a")).is_file()
            if tail[1] == "/sdcard/":
                return result("shared")
            if tail[1] == data + "/":
                return result("push")
            if stage and tail[1] == stage + "/":
                return result("stage")
        if cmd == "shell" and tail == ["-T", "run-as %s tar -cf - ." % pkg]:
            return result("tar", cut if fault == "cut" else archive, err=b"unreadable" if fault == "stderr" else b"")
        assert cmd == "shell" and len(tail) == 1, argv
        if line == "pm path " + pkg:
            return result("path", b"package:/base.apk")
        if line == "getprop apksim.package":
            return result("prop", pkg.encode() if how == "sim" else b"")
        if line == "test -w " + data:
            return result("access", status=int(how == "run-as"))
        if line == "cd " + data + " && find . -type d -print -o -type f -exec stat -c '%s %n' {} +":
            return result("inventory", b".\n3 ./old\n")
        if re.fullmatch("mkdir /data/local/tmp/apksim-replay-[a-f0-9]{32}", line):
            stage = line.split()[1]
            return result("reserve")
        if re.fullmatch("mkdir /sdcard/apksim-replay-[a-f0-9]{32}", line):
            movie = line.split()[1] + "/screen.mp4"
            return result("movie dir")
        if movie and line == "stat -c %s " + movie:
            return result("size", b"5")
        if movie and line == "rm " + movie + " && rmdir " + os.path.dirname(movie):
            return result("remove movie")
        app_dirs = ("files", "databases", "shared_prefs", "cache", "code_cache", "no_backup")
        clear = "rm -rf " + " ".join("./" + d for d in app_dirs)
        copy = clear + (" && cp -R %s/. ." % stage if stage else "")
        allowed = {
            "am force-stop " + pkg: "stop",
            "run-as %s true" % pkg: "run-as",
            "settings put system test 1": "settings",
            "settings put system font_scale 1": "font",
            "wm size 400x600": "set size",
            "wm density 320": "set density",
            "wm size reset": "reset size",
            "wm density reset": "reset density",
            "rm -rf " + " ".join(data + "/" + d for d in app_dirs) + " && mkdir -p " + data: "clear",
            "u=$(stat -c %%u %s) && chown -R $u:$u %s" % (data, data): "owner",
            "restorecon -R " + data: "label",
            "run-as %s sh -c %s" % (pkg, shlex.quote(copy)): "copy",
            "monkey -p %s -c android.intent.category.LAUNCHER 1" % pkg: "launch",
            "input keyevent 4": "input",
            "kill -INT 2345": "interrupt",
        }
        if stage:
            allowed["rm -rf " + stage] = "cleanup"
            allowed["chmod -R a+rX " + stage] = "chmod"
        if line in allowed:
            return result(allowed[line])
        raise AssertionError(argv)

    out, err = io.StringIO(), io.StringIO()
    argv = ["replay-adb.py", str(bundle), "-s", "fake", "--backup-dir", str(folder / "backup"), "--json", *args]
    with patch.object(sys, "argv", argv), patch.object(ra.subprocess, "run", run), \
            patch.object(ra.subprocess, "Popen", popen), \
            patch.object(ra.time, "sleep"), redirect_stdout(out), redirect_stderr(err):
        try:
            ra.main()
            ok = True
        except SystemExit as e:
            if isinstance(e.code, str):
                print(e.code, file=sys.stderr)  # what the CLI prints for an uncaught SystemExit
            if errors:
                assert e.code == 1
            if fail_cleanup:
                assert e.code == 1 or (fault == "stage" and str(e.code).startswith("adb push "))
                assert (stage or movie) in err.getvalue()
            ok = e.code == 0
    return ok, calls, out.getvalue() + err.getvalue()


with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    apk = root / "test.apk"
    apk.write_bytes(b"synthetic")
    for slot in (None, "full"):
        for opts in ([], ["--apk", str(apk)]):
            ok, calls, msg = replay(root, *opts, slot=slot)
            check(not ok and "--yes" in msg and not calls, "no adb before consent (slot %s, apk %s)" % (slot, bool(opts)))
        ok, calls, msg = replay(root, "--dry-run", "--apk", str(apk), slot=slot)
        check(ok and not calls and "input keyevent 4" in msg, "dry run needs neither consent nor adb")
    ok, calls, msg = replay(root, "--yes", "--apk", str(apk), slot=None)
    check(ok and calls == ["state", "install", "path", "stop", "font", "launch", "input"],
          "consent allows install and playback without a data archive")
    for fault, opts, expected in [(None, ["--require-build"], True), ("unavailable", [], True),
                                  ("unavailable", ["--require-build"], False), ("apk", [], False)]:
        ok, calls, msg = replay(root, "--yes", *opts, slot=None, build=True, fault=fault)
        check(ok == expected and "apk" in calls and ("stop" in calls) == expected,
              "installed build check (fault %s, required %s)" % (fault, bool(opts)))

for how, fault in [("direct", "backup"), ("direct", "missing"), ("direct", "short"), ("direct", "skipped"),
                   ("run-as", "cut"), ("run-as", "tar"), ("run-as", "stderr"), ("direct", "clear"),
                   ("direct", "shared"), ("direct", "push"), ("direct", "owner"), ("direct", "label"),
                   ("run-as", "reserve"), ("run-as", "stage"), ("run-as", "chmod"), ("run-as", "copy")]:
    with tempfile.TemporaryDirectory() as d:
        ok, calls, msg = replay(Path(d), "--yes", how=how, fault=fault)
        at = {"missing": "backup", "short": "inventory", "skipped": "backup", "cut": "tar", "stderr": "tar"}.get(fault, fault)
        check(not ok and at in calls and calls[calls.index(at)+1:] ==
              (["cleanup"] if fault in ("stage", "chmod", "copy") else []) and "pushed straight" not in msg,
              "%s: stop at %s failure" % (how, fault))

for how in ("direct", "run-as"):
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        backup = root / "backup"
        backup.mkdir(mode=0o755)
        old = backup / "data.tar"
        old.write_text("prior")
        prior = backup / pkg / "old"
        prior.parent.mkdir()
        prior.write_text("prior")
        mode = backup.stat().st_mode
        ok, calls, msg = replay(root, "--yes", how=how)
        actions = (["backup", "inventory", "settings", "shared", "clear", "push", "owner", "label"] if how == "direct" else
                   ["run-as", "tar", "settings", "shared", "reserve", "stage", "chmod", "copy", "cleanup"])
        check(ok and calls == ["state", "path", "stop", "prop", "access", *actions, "font", "launch", "input"] and
              prior.read_text() == old.read_text() == "prior" and
              backup.stat().st_mode == mode and any(p.read_bytes() == (archive if how == "run-as" else b"old")
              for p in backup.glob("*/data.tar" if how == "run-as" else "*/*/old")),
              how + ": save a fresh backup, leave earlier files and permissions alone, then play")
    with tempfile.TemporaryDirectory() as d:
        ok, calls, msg = replay(Path(d), "--yes", "--no-backup", how=how, slot="empty")
        check(ok and ("clear" if how == "direct" else "copy") in calls and
              not set(calls).intersection({"backup", "tar", "cleanup", "stage", "probe"}),
              how + ": an intentionally empty checkpoint clears the app without touching staging")

with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    ok, calls, msg = replay(root, "--yes", how="sim")
    check(ok and "push" in calls and "owner" not in calls and "label" not in calls,
          "the simulator's directly writable slot needs no Android uid or labels")
    old = root / "prior"
    old.write_text("prior")
    for arg in ("--capture", "--logcat"):
        ok, calls, msg = replay(root, "--yes", arg, str(old), slot=None)
        check(not ok and not calls and old.read_text() == "prior", arg + " leaves an existing output alone")
    log = root / "log"
    ok, calls, msg = replay(root, "--yes", "--logcat", str(log), slot=None)
    check(ok and log.read_bytes() == b"log", "logcat to a new file")

for fault in ("record", "movie", "short movie", "concurrent", None):
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        dest = root / "capture.mp4"
        ok, calls, msg = replay(root, "--yes", "--capture", str(dest), slot=None, fault=fault)
        if fault:
            preserved = dest.read_bytes() == b"prior" if fault == "concurrent" else not dest.exists()
            check(not ok and "record" in calls and ("movie" in calls) == (fault != "record") and
                  "remove movie" not in calls and preserved and "device screen recorded" not in msg,
                  "keep the remote file on %s failure" % fault)
        else:
            check(ok and calls[-4:] == ["interrupt", "size", "movie", "remove movie"] and dest.read_bytes() == b"movie",
                  "remove only our own movie after a successful copy")

for fault, primary in [(None, ""), ("stage", "adb push"), ("copy", "could not put the app's data back")]:
    with tempfile.TemporaryDirectory() as d:
        ok, calls, msg = replay(Path(d), "--yes", how="run-as", fault=fault, fail_cleanup=True)
        check(not ok and calls[-1] == "cleanup" and "launch" not in calls and primary in msg and
              "private app data" in msg and re.search("/data/local/tmp/apksim-replay-[a-f0-9]{32}", msg),
              "staging cleanup failure stops playback and preserves the restore error (fault %s)" % fault)

for fault in (None, "input", "launch"):
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        dest, log = root / "capture.mp4", root / "log"
        ok, calls, msg = replay(root, "--yes", "--capture", str(dest), "--logcat", str(log),
                                slot=None, fault=fault, fail_cleanup=True)
        if fault == "launch":
            reported = "could not launch" in msg
        else:
            report = json.JSONDecoder().raw_decode(msg)[0] if msg.startswith("{") else {}
            failures = report.get("failed", [])
            reported = (len(failures) == (2 if fault else 1) and "/sdcard/apksim-replay-" in failures[-1]
                        and (not fault or "input keyevent 4" in failures[0]))
        check(not ok and calls[-2:] == ["remove movie", "log-d"] and reported and
              re.search("/sdcard/apksim-replay-[a-f0-9]{32}/screen.mp4", msg) and
              dest.read_bytes() == b"movie" and log.read_bytes() == b"log",
              "movie cleanup failure keeps the saved movie, log and replay outcome (fault %s)" % fault)

with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    apk = root / "test.apk"
    apk.write_bytes(b"synthetic")
    ok, calls, msg = replay(root, "--yes", "--apk", str(apk), "--capture", str(root / "movie"), how="sim")
    check(not ok and calls == ["state", "prop"] and "--capture" in msg,
          "refuse unsupported simulator capture before installation or any other device change")

for op, error in [("reset size", "timeout"), ("reset density", "unavailable"), ("size", "timeout"),
                  ("log-d", "disconnect"), ("log-d", "timeout"), ("log-d", "unavailable"),
                  ("log-d", "race"), ("log-d", "missing parent"), (None, None)]:
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        movie = root / "capture.mp4"
        log = root / ("missing/log" if error == "missing parent" else "log")
        ok, calls, msg = replay(root, "--yes", "--capture", str(movie), "--logcat", str(log),
                                slot=None, display=True, errors={op: error})
        report = json.JSONDecoder().raw_decode(msg)[0] if msg.startswith("{") else {}
        expected = b"prior" if error == "race" else None if op == "log-d" else b"log"
        check(ok == (op is None) and report.get("played") == 1 and len(report["failed"]) == int(op is not None)
              and calls[calls.index("input") + 1:][:3] == ["reset size", "reset density", "interrupt"]
              and calls[-1] == "log-d" and "private partial output" not in msg
              and ("device log written" in msg) == (op != "log-d")
              and (log.read_bytes() if log.exists() else None) == expected
              and (not movie.exists() if op == "size" else movie.read_bytes() == b"movie"),
              "reset, capture and logcat finish independently (%s, %s)" % (op, error))


@contextmanager
def failed_log_write(path, mode):
    with open(path, mode) as f:
        yield f
    raise OSError("log flush failed")


with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    log = root / "log"
    with patch.object(ra, "open", failed_log_write, create=True):
        ok, calls, msg = replay(root, "--yes", "--logcat", str(log), slot=None)
    check(not ok and not log.exists() and "log flush failed" in json.JSONDecoder().raw_decode(msg)[0]["failed"][0],
          "a local write failure after the dump leaves no published log")
    ok, calls, msg = replay(root, "--yes", "--capture", str(root / "movie"), "--logcat", str(log),
                            slot=None, errors={"client": "stuck"})
    check(not ok and calls[-1] == "log-d" and log.read_bytes() == b"log" and "cannot stop client" in msg,
          "failure to stop a stuck capture client still allows log collection")

for fault in ("input", "launch"):
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        ok, calls, msg = replay(root, "--yes", "--capture", str(root / "movie"), "--logcat", str(root / "log"),
                                slot=None, display=True, fault=fault,
                                errors={"reset size": "timeout", "size": "unavailable", "log-d": "disconnect"})
        if fault == "input":
            failures = json.JSONDecoder().raw_decode(msg)[0]["failed"]
            primary = len(failures) == 4 and "input keyevent 4" in failures[0]
        else:
            primary = "could not launch" in msg
        check(not ok and primary and "reset density" in calls and calls[-1] == "log-d"
              and "reset" in msg and "screen capture" in msg and "logcat" in msg
              and not (root / "movie").exists() and not (root / "log").exists(),
              "multiple finalizer failures preserve the %s error" % fault)

sys.exit(1 if bad else 0)
