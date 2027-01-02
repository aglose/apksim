#!/usr/bin/env python3
"""Tests of scripts/art-ready.py itself: it must fail an app that draws nothing, ignores taps or logs a missing call.

A small stand-in for an engine (this file with --fake) speaks the control protocol, so no Java, APK or display is
needed and the tests run anywhere Python does.
"""
import importlib.util
import json
import os
from pathlib import Path
import re
import socket
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
spec = importlib.util.spec_from_file_location("art_ready", HERE / "art-ready.py")
ready = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ready)

WIDTH, HEIGHT = 822, 1782


def picture(blocks, ground=(250, 250, 250)):
    """Rows of a screen with a striped block, which has edges as text does, at each (x, y, width, height)."""
    rows = [bytearray(bytes(ground) * WIDTH) for _ in range(HEIGHT)]
    for x, y, w, h in blocks:
        stripes = b"".join(bytes(ground) if i // 6 % 2 else b"\x10\x10\x40" for i in range(w))
        for line in rows[y:y + h]:
            line[3 * x:3 * (x + w)] = stripes
    return rows


SCREENS = {
    "home": [("Welcome", 300, True), ("Open list", 900, True), ("Settings", 1500, True)],
    "list": [("First entry", 300, True), ("Second entry", 600, True), ("Close list", 900, True)],
}


def fake(mode, argv):
    """The stand-in: two screens, a tap at y 900 goes from one to the other."""
    if mode == "crash":
        print("[apksim] art: Landroid/view/Missing;.call()V\n  in LMain;.onCreate()V", file=sys.stderr)
        return 2
    server = socket.create_server(("127.0.0.1", 0))
    banner = "default engine" if mode == "wrong engine" else "experimental art engine"
    print(f"[apksim] {banner}", f"[apksim] control port {server.getsockname()[1]}",
          "[apksim] first-frame 12 ms", sep="\n", file=sys.stderr, flush=True)
    if mode == "frame only":
        server.close()
        print("half a line[apksim] art: Landroid/view/Late;.call()V", file=sys.stderr)
        return 2
    if mode == "unsupported":
        print("W/App: could not start the player\njava.lang.UnsupportedOperationException: Landroid/media/Player;.play()V",
              file=sys.stderr, flush=True)
    if mode == "exception":
        print("E/App: failed\njava.lang.IllegalStateException: no display 12", file=sys.stderr, flush=True)
    if mode == "network":
        print("W/App: offline\njava.net.UnknownHostException: example.org", file=sys.stderr, flush=True)
    screen, taps, connection = "home", 0, server.accept()[0]
    with connection, connection.makefile("rwb") as f:
        for raw in f:
            verb, _, arg = raw.decode().strip().partition(" ")
            shown, answer = SCREENS[screen], "ok"
            drawn = [] if mode == "blank" else [(100, y - 40, 500, 80) for _, y, _ in shown]
            if mode == "faint" and drawn:
                drawn = [(100, 300, 40, 12)]
            if mode == "stuck picture":
                drawn = [(100, y - 40, 500, 80) for _, y, _ in SCREENS["home"]]
            if mode == "one label unpainted" and screen == "list":  # its underline is there
                drawn = [drawn[0], (100, 640, 5, 2), drawn[2]]
            if verb == "nodes":
                twice = 3 if mode == "twice" else 1
                answer = "" if mode == "nameless" else " ; ".join(
                    f'[100,{y - 40},600,{y + 40}] clickable text="{text}" role="Button" actions="click"' for text, y, _ in shown * twice)
                if mode == "asks" and not taps:
                    answer = ('[100,700,700,800] text="Allow App to use your camera on this simulated device." ; '
                              '[100,900,400,980] clickable text="Don\u2019t allow"')
            elif verb == "tap" and mode == "asks" and not taps:
                taps += 1
            elif verb == "tap":
                taps += 1
                if mode != "dead" and arg.split()[1] == "900":
                    screen = "list" if screen == "home" else "home"
            elif verb == "recreate" and mode == "forgetful":
                screen = "home"
            elif verb == "recreate" and mode == "dies on recreate":
                print("[apksim] art: app exception: java.lang.NullPointerException", file=sys.stderr, flush=True)
                os._exit(10)
            elif verb == "shot":
                ready.write_png(arg, WIDTH, picture(drawn))
            elif verb == "redraw":
                answer = f"ok drawn={hash((tuple(drawn), taps if mode == 'stuck picture' else 0)):x}"
            elif verb == "stats":
                answer = f"frames=3 heapUsedMb=5 footprintMb={ {'large': 300, 'roomy': 100}.get(mode, 70)} cpuMs=10 pid=1"
            f.write((answer + "\n").encode())
            f.flush()
            if verb == "quit":
                return 0
    return 0


STEPS = [{"tap": "Open list", "shows": ["First entry"], "gone": ["Welcome"]}]


class Checker(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory()
        cls.dir = Path(cls.scratch.name)
        cls.apk = cls.dir / "app.apk"
        with zipfile.ZipFile(cls.apk, "w") as z:
            z.writestr("classes.dex", b"")
        cls.app = {"name": "app", "stack": "view", "path": str(cls.apk), "steps": STEPS}
        row = ready.record(cls.engine("roomy", "default"), cls.app, cls.apk, cls.dir / "ref/app", 0)
        assert row["usable"], row["failures"]

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    @staticmethod
    def engine(mode, name="art"):
        made = ready.Engine(name, command=[sys.executable, str(Path(__file__).resolve()), "--fake", mode])
        if name == "default":  # its own launcher is not a command that can be replaced
            made.argv = lambda app, apk, limit: [*made.command, str(apk)]
            made.prepare = lambda apk: None
        return made

    def judge(self, mode, reference=True, patience=0.5, **changes):
        app = dict(self.app, **changes)
        ref = ready.load_reference(self.dir / "ref", app, self.apk) if reference else None
        wait, act = ready.look, ready.perform  # with short waits, as nothing here is slow
        ready.look = lambda live, stage, row, r, ignore, _, against=None, given=patience: wait(live, stage, row, r, ignore, given, against)
        ready.perform = lambda live, step, index, row, r, patience: act(live, step, index, row, r, 0.5)
        try:
            return ready.run(self.engine(mode), app, self.apk, self.dir / "out", ref, 0)
        finally:
            ready.look, ready.perform = wait, act

    def fails(self, mode, kind, text="", **more):
        row = self.judge(mode, **more)
        self.assertFalse(row["usable"], mode)
        self.assertEqual(row["kind"], kind, row["failures"])
        self.assertIn(text, row["failures"][0])
        return row

    def test_pinned_path_is_canonical(self):
        # A lexical parent component in an APK path can make the Android asset loader reject it.
        apk = self.apk.parent / ".." / self.apk.parent.name / self.apk.name
        fetch = lambda entry, cache: (str(apk), None)
        with patch.object(ready.runpy, "run_path", return_value={"fetch": fetch}):
            app = {"name": "pinned", "pinned": "wireguard"}
            self.assertEqual(ready.find_apk(app, self.dir, None), self.apk.resolve())

    def test_native_options(self):
        native = self.dir / "native.apk"
        with zipfile.ZipFile(native, "w") as z:
            z.writestr("lib/arm64-v8a/libtest.so", b"")
        with patch.object(ready.art_jdk, "tool", return_value="java"):
            for apk in self.apk, native:
                args = ready.Engine().argv(self.app, apk, 30)
                options = args[:args.index("-jar")]
                self.assertIn("@" + str(ready.ROOT / "art/jvm.options"), options)
                self.assertEqual("@" + str(ready.ROOT / "art/jvm-native.options") in options, apk == native)
                self.assertEqual("--allow-native" in args, apk == native)
                self.assertEqual("--translate-arm64" in args, apk == native)
                self.assertIn("--no-network", args)

    def test_installed_engine_uses_its_launcher_and_writable_state(self):
        prefix = self.dir / "installed package"
        home = self.dir / "fresh state"
        with self.assertRaises(ready.SetupError):
            ready.Engine.installed(prefix, home)
        (prefix / "work/jre/bin").mkdir(parents=True)
        java = prefix / "work/jre/bin/java"
        java.touch()
        launcher = prefix / "apksim"
        launcher.touch()
        launcher.chmod(0o755)
        with self.assertRaises(ready.SetupError):
            ready.Engine.installed(prefix, home)
        (prefix / "work/release").write_text("test")
        if os.name != "nt":
            with self.assertRaises(ready.SetupError):
                ready.Engine.installed(prefix, home)
        java.chmod(0o755)
        engine = ready.Engine.installed(prefix, home)
        args = engine.argv(self.app, self.apk, 30)
        self.assertEqual(args[:4], [str(launcher.resolve()), "--engine", "art", "--no-defaults"])
        self.assertIn("--headless", args)
        self.assertIn("--no-network", args)
        overrides = dict(APKSIM_JDK="developer-kit", APKSIM_JAVA="host-java", APKSIM_SANDBOX_TEST="exit",
                         JAVA_TOOL_OPTIONS="-Xmx32m", JDK_JAVA_OPTIONS="-Xint", APKSIM_NOCACHE="1")
        with patch.dict(os.environ, overrides):
            env = engine.env()
            self.assertFalse(overrides.keys() & env.keys())
            self.assertEqual(env["HOME"], str(home))
            self.assertEqual(env["APKSIM_HOME"], str(home))

    def test_wrong_engine(self):
        self.fails("wrong engine", "wrong engine")

    def test_optimizing_compiler_is_for_flutter_and_plain_javascript(self):
        plain, flutter, bytecode, script = (self.dir / (n + ".apk") for n in ("plain", "flutter", "bytecode", "script"))
        for path, name, bundle in ((plain, "libreactnative.so", None), (flutter, "libflutter.so", None),
                                   (bytecode, "libhermes.so", bytes.fromhex("c61fbc03c103191f")), (script, "libhermes.so", b"var __BUNDLE")):
            with zipfile.ZipFile(path, "w") as z:
                z.writestr("lib/arm64-v8a/" + name, b"")
                if bundle:
                    z.writestr("assets/index.android.bundle", bundle)
        with patch.object(ready.art_jdk, "tool", return_value="java"):
            for apk in plain, flutter, bytecode, script:
                args = ready.Engine().argv(self.app, apk, 30)
                self.assertEqual("@" + str(ready.ROOT / "art/jvm-c2.options") in args, apk in (flutter, script))

    def test_mac_allocator_matches_launcher(self):
        # A Mac has case-sensitive environment keys. Windows os.environ uppercases even mocked entries.
        with patch.object(ready.platform, "system", return_value="Darwin"), patch.object(os, "environ", {}):
            self.assertEqual(ready.Engine().env()["MallocSpaceEfficient"], "1")
            os.environ["MallocSpaceEfficient"] = "0"
            self.assertEqual(ready.Engine().env()["MallocSpaceEfficient"], "0")

    def test_missing_memory_cannot_pass(self):
        for mine, theirs in ((-1, 100), (70, -1), (0, 100), (70, 0)):
            row = {"stack": "view", "usable": True, "footprintMb": mine}
            row["limits"] = ready.limits(row, {"footprintMb": theirs})
            total = ready.summary([row], 90)
            self.assertFalse(total["ready"])
            self.assertEqual(total["largerThanDefault"], 0)
            self.assertEqual(total["footprintUnavailable"], 1)

    def test_good(self):
        row = self.judge("good")
        self.assertEqual((row["usable"], row["failures"], row["logged"]), (True, [], []))
        self.assertEqual(set(row["stages"]), set(ready.STAGES))
        self.assertEqual(len(row["tapMs"]), 1)
        self.assertEqual(row["footprintMb"], 70)
        self.assertTrue((self.dir / "out/changed-compared.png").is_file())

    def test_good_without_reference(self):
        self.assertTrue(self.judge("good", reference=False)["usable"])

    def test_blank(self):
        self.fails("blank", "blank screen", "one colour")
        self.fails("blank", "blank screen", "one colour", reference=False)

    def test_almost_empty(self):
        self.fails("faint", "blank screen")

    def test_dead(self):
        self.fails("dead", "dead interaction")
        self.fails("dead", "dead interaction", reference=False)

    def test_picture_must_change_too(self):
        self.fails("stuck picture", "dead interaction", "not the picture")

    def test_every_label_must_be_painted(self):
        self.fails("one label unpainted", "not drawn", "changed: 'second entry' in the nodes")
        self.assertTrue(self.judge("one label unpainted", reference=False)["usable"])

    def test_unsupported_in_log(self):
        self.fails("unsupported", "logged", "Landroid/media/Player;.play()V")

    def test_exception_in_log(self):
        self.fails("exception", "logged", "IllegalStateException")
        row = self.judge("network")
        self.assertIn("UnknownHostException", row["failures"][0])

    def test_crash(self):
        self.fails("crash", "unsupported", "Landroid/view/Missing;.call()V / in LMain;.onCreate()V")

    def test_ends_after_the_frame(self):
        self.fails("frame only", "unsupported", "exit 2, Landroid/view/Late;.call()V")

    def test_recreate(self):
        self.fails("forgetful", "content differs", "recreated")
        self.fails("dies on recreate", "guest exception", "NullPointerException")

    def test_permission_request_is_refused_first(self):
        # The prompt itself ends the wait for the app's content: the patience is not used up first.
        row = self.judge("asks", patience=12)
        self.assertEqual((row["usable"], row["prompts"]), (True, 1), row["failures"])
        self.assertLess(row["contentMs"], 8000)

    def test_drawn_twice(self):
        self.fails("twice", "content differs", "twice")

    def test_nameless_screen_is_judged_by_its_picture(self):
        row = self.judge("nameless")
        self.assertTrue(row["usable"], row["failures"])
        self.assertEqual({s["by"] for s in row["stages"].values()}, {"picture"})
        self.assertEqual(row["taps"], {"0": [350, 900]})

    def test_limits_do_not_make_unusable(self):
        row = self.judge("large")
        self.assertTrue(row["usable"])
        self.assertIn("footprint 300", row["limits"][0])
        self.assertFalse(ready.summary([row], 90)["ready"])

    def test_already_there_proves_nothing(self):
        steps = [{"tap": "Open list", "shows": ["Settings"]}]
        self.fails("good", "dead interaction", "was there before", reference=False, steps=steps)

    def test_stale_reference(self):
        with self.assertRaises(ready.SetupError):
            ready.load_reference(self.dir / "ref", dict(self.app, steps=[{"back": True, "gone": ["x"]}]), self.apk)
        path = self.dir / "old/app/reference.json"
        path.parent.mkdir(parents=True)
        kept = json.loads((self.dir / "ref/app/reference.json").read_text(encoding="utf-8"))
        path.write_text(json.dumps({**kept, "format": 1}), encoding="utf-8")
        with self.assertRaises(ready.SetupError):
            ready.load_reference(self.dir / "old", self.app, self.apk)

    def test_reference_cannot_be_its_own_output(self):
        path = self.dir / "same.json"
        path.write_text(json.dumps({"apps": [self.app]}))
        ref = self.dir / "ref"
        for out in (ref / ".." / "ref", ref / "app" / "run"):
            args = ["--set", str(path), "--out", str(out), "--reference", str(ref)]
            self.assertEqual(ready.main(args, self.engine("good")), 2)
            self.assertTrue((ref / "app/reference.json").is_file())
        parent = self.dir / "nested"
        nested = parent / "app" / "ref"
        nested.mkdir(parents=True)
        args = ["--set", str(path), "--out", str(parent), "--reference", str(nested)]
        self.assertEqual(ready.main(args, self.engine("good")), 2)
        self.assertTrue(nested.is_dir())

    def test_protect_reference(self):
        ref = self.dir / "ref"
        with self.assertRaises(ready.SetupError):
            ready.protect_reference(ref, self.dir / "results", ref / "app/reference.json", [self.app])
        # Emulate a filesystem returning ENOENT instead of ENOTDIR below a regular file.
        real_stat = Path.stat

        def missing_below_file(path, *args, **kwargs):
            if self.apk in path.parents:
                raise FileNotFoundError(2, "No such file or directory", str(path))
            return real_stat(path, *args, **kwargs)

        with patch.object(Path, "stat", missing_below_file), self.assertRaises(ready.SetupError):
            ready.protect_reference(ref, self.apk / "invalid", None, [self.app])
        for out in (self.apk, self.apk / "invalid", self.apk / "missing" / "subfolder"):
            with self.subTest(out=out), self.assertRaises(ready.SetupError):
                ready.protect_reference(ref, out, None, [self.app])
        ready.protect_reference(ref, self.dir / "missing" / "subfolder", None, [self.app])
        if os.name != "nt":
            link = self.dir / "linked-report"
            os.link(ref / "app/reference.json", link)
            with self.assertRaises(ready.SetupError):
                ready.protect_reference(ref, self.dir / "results", link, [self.app])
            alias = self.dir / "alias"
            alias.mkdir()
            (alias / "app").symlink_to(ref / "app", target_is_directory=True)
            with self.assertRaises(ready.SetupError):
                ready.protect_reference(alias, ref, None, [self.app])

    def test_main(self):
        path = self.dir / "set.json"
        path.write_text(json.dumps({"apps": [self.app, {"name": "other", "excluded": "why"}]}))
        args = ["--set", str(path), "--out", str(self.dir / "main"), "--idle", "0", "--json", str(self.dir / "r.json"),
                "--reference", str(self.dir / "ref")]
        self.assertEqual(ready.main(args, self.engine("good")), 0)
        report = json.loads((self.dir / "r.json").read_text(encoding="utf-8"))
        self.assertEqual((report["summary"]["apps"], report["summary"]["usable"], report["summary"]["excluded"]), (1, 1, 1))
        self.assertEqual(ready.main(args, self.engine("crash")), 1)
        self.assertEqual(ready.main([*args, "--only", "nobody"], self.engine("good")), 2)


class Parts(unittest.TestCase):
    def test_png(self):
        rows = picture([(10, 10, 300, 40)])
        path = Path(tempfile.mkdtemp()) / "a.png"
        ready.write_png(path, WIDTH, rows)
        self.assertEqual(ready.read_png(path.read_bytes()), (WIDTH, HEIGHT, rows))
        path.unlink()
        path.parent.rmdir()

    def test_png_filters(self):
        import struct, zlib
        want = [bytes((x * 7 + y * 31 + c * 50) % 256 for x in range(5) for c in range(4)) for y in range(5)]
        raw, prior = b"", bytes(20)
        for kind, row in enumerate(want):  # each row with its own filter, 0 to 4
            out = bytearray()
            for i, v in enumerate(row):
                a, b, c = row[i - 4] if i > 3 else 0, prior[i], prior[i - 4] if i > 3 else 0
                p = a + b - c
                paeth = min((a, b, c), key=lambda n: abs(p - n))
                out.append((v - (0, a, b, (a + b) // 2, paeth)[kind]) % 256)
            raw, prior = raw + bytes([kind]) + out, row
        chunk = lambda k, d: struct.pack(">I", len(d)) + k + d + bytes(4)
        data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 5, 5, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw))
        self.assertEqual(ready.read_png(data)[2], [bytearray(b for i, b in enumerate(r) if i % 4 != 3) for r in want])

    def test_empty(self):
        measure = lambda rows: ready.measure((WIDTH, HEIGHT, rows))
        self.assertEqual(ready.empty(measure(picture([]))), "one colour")
        gradient = [bytearray(bytes((y // 8, y // 8, 90)) * WIDTH) for y in range(HEIGHT)]
        self.assertIn("no detail", ready.empty(measure(gradient)))
        full = measure(picture([(60, y, 700, 60) for y in range(200, 1500, 100)]))
        self.assertIsNone(ready.empty(full))
        self.assertIn("default engine", ready.empty(measure(picture([(60, 200, 300, 60)])), full))

    def test_undrawn(self):
        box, line = [0, 0, 200, 100], picture([])
        for row in line[90:92]:
            row[:600] = bytes(600)
        text, underline = (WIDTH, HEIGHT, picture([(20, 20, 100, 40)])), (WIDTH, HEIGHT, line)
        self.assertEqual(ready.undrawn([["a", box]], text, [["a", box]], underline), ["a"])
        self.assertEqual(ready.undrawn([["a", box]], text, [["a", box]], text), [])
        self.assertEqual(ready.undrawn([["a", box]], underline, [["a", box]], underline), [])
        self.assertEqual(ready.undrawn([["b", box]], text, [["a", box]], underline), [])

    def test_undrawn_in_a_control_with_edges(self):
        """What a control draws around its text or icon does not stand in for it."""
        def key(content):  # a dark round key, 180 pixels across
            rows = picture([])
            for y in range(180):
                half = int((90 ** 2 - (y - 89.5) ** 2) ** 0.5)
                rows[y][3 * (90 - half):3 * (90 + half)] = b"\x40\x80\x40" * (2 * half)
            if content:  # a plus, whose middle is as plain as a text cursor
                for y in range(75, 105):
                    a, b = (75, 105) if 88 <= y < 92 else (88, 92)
                    rows[y][3 * a:3 * b] = b"\xff" * 3 * (b - a)
            return WIDTH, HEIGHT, rows

        def field(value, cursor=False, hint=True):  # an outlined field, its hint on the border
            rows = picture([(30, 0, 300, 20)] * hint + [(30, 40, 120, 36)] * value)
            for y in range(110):
                for x in (2, 698) if 2 < y < 108 else ():
                    rows[y][3 * x:3 * x + 9] = bytes(9)
                if cursor and 36 <= y < 80:
                    rows[y][3 * 154:3 * 158] = bytes(12)
            return WIDTH, HEIGHT, rows

        def lost(want, got, box, mine=None):
            return bool(ready.undrawn([["a", box]], want, [["a", mine or box]], got))

        round_key, box = [0, 0, 180, 180], [0, 0, 702, 110]
        self.assertTrue(lost(key(True), key(False), round_key))
        self.assertFalse(lost(key(True), key(True), round_key))
        self.assertFalse(lost(key(False), key(False), round_key))
        self.assertTrue(lost(field(True), field(False), box))
        self.assertTrue(lost(field(True, True), field(False, True), box))
        self.assertFalse(lost(field(True, True), field(True), box))
        self.assertFalse(lost(field(False, True), field(False), box))  # a cursor blinks
        # One engine names the whole item, the other the text in it.
        item = (WIDTH, HEIGHT, picture([(80, 30, 40, 40), (60, 100, 80, 24)]))
        self.assertFalse(lost(item, item, [0, 0, 200, 160], [0, 96, 200, 128]))
        self.assertTrue(lost(item, (WIDTH, HEIGHT, picture([(80, 30, 40, 40)])), [0, 0, 200, 160], [0, 96, 200, 128]))

    def test_alike(self):
        a = (WIDTH, HEIGHT, picture([(60, 200, 700, 60), (60, 900, 300, 60)]))
        b = (WIDTH, HEIGHT, picture([(400, 1500, 300, 60)]))
        self.assertGreater(ready.alike(a, a), 0.99)
        self.assertLess(ready.alike(a, b), 0.3)
        self.assertEqual(ready.alike(a, (WIDTH, HEIGHT, picture([]))), 0)

    def test_nodes(self):
        answer = ('[0,0,100,40] clickable text="Say \\"hi\\"" role="Button" actions="click" ; [0,50,100,90] offscreen text="Far" ; '
                  '[-600,0,-100,40] text="Left" ; [0,100,100,140] field text="78" hint="Number"')
        nodes = ready.parse_nodes(answer)
        self.assertEqual([n["labels"] for n in nodes], [['say "hi"'], ["#", "number"]])
        self.assertTrue(ready.shows(nodes, "78"))
        self.assertFalse(ready.shows(nodes, "79"))
        self.assertEqual(ready.target(nodes, "say"), [50, 20])

    def test_normal(self):
        self.assertEqual(ready.normal("9:37:46 AM"), ready.normal("12:05:01 p.m."))
        self.assertEqual(ready.normal("Sun, 27 Dec"), ready.normal("Wed, 3 January"))
        self.assertEqual(ready.normal("\ue5d2 Menu\n"), "menu")
        self.assertNotEqual(ready.normal("May"), ready.normal("June"))

    def test_compare(self):
        got = ready.compare(["first name", "ok"], ["your first name, required", "ok"])
        self.assertEqual((got["recall"], got["precision"]), (1.0, 0.5))
        self.assertEqual(ready.compare(["ok"], ["book"])["missing"], ["ok"])
        self.assertEqual(ready.compare(["a", "b"], [])["recall"], 0)

    def test_scan(self):
        log = ("[apksim] art: interpreting ARM64 Android libraries\nD/ViewUtils: Could not find method x. Oh well...\n"
               "java.lang.IllegalStateException: id 12\n\tat dev.apksim.art.Vm\n")
        self.assertEqual(ready.scan(log), ["java.lang.IllegalStateException: id 12"])
        theirs = ready.scan("12-27 09:37:30.806 34961 82426081 E Loader : java.lang.IllegalStateException: id 7\n")
        self.assertEqual(ready.scan(log, theirs), [])
        self.assertEqual(ready.scan("java.net.UnknownHostException: a", ["java.net.ConnectException: b"]), [])
        self.assertTrue(ready.scan("[apksim] art: ARM64 unsupported import eglGetDisplay", theirs))

    def test_set(self):
        good = {"name": "a", "stack": "view", "path": "a.apk", "steps": STEPS}
        ready.check_app(good)
        ready.check_app({**good, "steps": [], "noInteraction": "nothing to press"})
        for bad in ({"name": "."}, {"name": ".."}, {"steps": [{"wait": 1, "moves": True}]},
                    {"steps": [{"tap": "x"}]}, {"stack": "web"}, {"pinned": "a"}, {"name": "../a"},
                    {"steps": [{"tap": "x", "back": True, "gone": ["x"]}]}):
            with self.assertRaises(ready.SetupError):
                ready.check_app({**good, **bad})

    def test_public_set(self):
        """A set in the repository names only pinned public apps."""
        for path in HERE.glob("art-ready-*.json"):
            for app in ready.load_set(path):
                self.assertTrue(app.get("pinned"), app["name"])


if __name__ == "__main__":
    if sys.argv[1:2] == ["--fake"]:
        raise SystemExit(fake(sys.argv[2], sys.argv[3:]))
    unittest.main()
