#!/usr/bin/env python3
"""Exercise flutter-run-check.py up to a fake first build failure, without Flutter, adb or a simulator."""
import os, runpy, shutil, sys, tempfile
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch


def check(expected, *args):
    log = StringIO()
    with patch.object(sys, "argv", [str(driver), *map(str, args)]), redirect_stdout(log), redirect_stderr(log), \
         patch("shutil.rmtree", side_effect=AssertionError("recursive removal")), patch("socket.socket"), \
         patch("socket.create_connection", side_effect=AssertionError("control before launch")), \
         patch("subprocess.Popen", side_effect=AssertionError("unexpected launch")), patch("subprocess.run") as build:
        build.return_value.returncode = 1
        try:
            runpy.run_path(str(driver), run_name="__main__")
        except SystemExit as e:
            assert e.code == expected, (args, e.code, log.getvalue())
        else:
            raise AssertionError("missing exit")
        if expected == 2:
            build.assert_not_called()
        else:
            build.assert_called_once()
            assert str(build.call_args.kwargs["cwd"].parent / "build.log") in log.getvalue()


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    driver = root / "scripts/flutter-run-check.py"
    driver.parent.mkdir()
    for name in (driver.name, "flutter-check.py"):
        shutil.copyfile(Path(__file__).with_name(name), driver.with_name(name))
    fixture = root / "testapks/flutter-fixture"
    (fixture / "lib").mkdir(parents=True)
    (fixture / "build.sh").write_text("VERSION=fake\n")
    (fixture / "lib/main.dart").write_text("homeBand = Color(0xFFFF00AA)")
    flutter = root / "work/flutter-sdk/fake/flutter/bin/flutter"
    flutter.parent.mkdir(parents=True)
    flutter.touch()
    shared = root / "shared"
    shared.mkdir()
    apk = shared / "app.log"
    apk.write_text("input")
    link = root / "link"
    link.symlink_to(shared)
    env = dict(HOME=str(root), JAVA_HOME=tmp, PATH="")
    with patch.dict(os.environ, env, clear=True), patch.object(tempfile, "tempdir", str(root)):
        check(2, "--out", shared)
        check(2, apk, "--out", shared)
        check(2, "--out", link / "child")
        check(2, "--out", root / "missing/../link/../other")
        check(2, "--out", fixture / "build/output")  # ignored by copytree even if the guard regresses
        assert apk.read_text() == "input" and list(shared.iterdir()) == [apk]
        assert not (root / "other").exists() and not (fixture / "build").exists()
        empty = root / "empty"
        empty.mkdir()
        alias = root / "alias"
        alias.symlink_to(empty)
        check(2, "--out", alias)
        # A link in the fixture must not import files from outside the project.
        linked = fixture / "lib/shared"
        linked.symlink_to(shared)
        check(2, "--out", root / "linked-project")
        assert apk.read_text() == "input"
        linked.unlink()
        check(1, "--out", empty)
        (empty / "build.log").write_text("first")
        check(2, "--out", empty)
        assert (empty / "build.log").read_text() == "first"
        check(1)
        check(1)
        assert len(list((root / "work/flutter-run-check").glob("run-*/build.log"))) == 2
        assert not list(root.glob("flutter-check-*"))
print("flutter-run-output-check: passed")
