#!/usr/bin/env python3
"""Check simulator selection without contacting CoreSimulator or changing any device."""
import contextlib
import io
import os
from pathlib import Path
import runpy
import sys
import tempfile
from unittest.mock import patch

LAUNCHER = Path(__file__).resolve().parents[1] / "ipasim"
UDID = "12345678-1111-2222-3333-123456abcdef"


def launch(state, *args):
    with patch.object(sys, "platform", "darwin"), patch.object(sys, "argv", [str(LAUNCHER), *args, state]), \
            patch.dict(os.environ, {"APKSIM_HOME": state}), patch("os.access", return_value=True), \
            patch("os.execv") as execute:
        runpy.run_path(str(LAUNCHER), run_name="__main__")
        return execute.call_args.args[1]


def main():
    with tempfile.TemporaryDirectory() as state:
        args = launch(state, "--ios-udid", UDID)
        assert args[0].endswith("/apksim-ios-coresim")
        assert "--headless" in args
        assert args[args.index("--ios-udid") + 1] == UDID.upper()
        assert "--ios-profile" not in args and "--ios-keep" not in args and "--fresh" not in args
        args = launch(state, "--ios-backend", "uikitmac", "--window", "front", "--location", "-33.87,151.21")
        assert "--headless" not in args and args[args.index("--window") + 1] == "front"
        assert args[args.index("--location") + 1] == "-33.87,151.21"
        args = launch(state, "--ios-udid", UDID, "--ios-device-set", "my devices", "--ios-profile", "full")
        assert args[args.index("--ios-device-set") + 1] == str(Path("my devices").absolute())
        assert args[args.index("--ios-profile") + 1] == "full"
        for bad in (["--ios-udid", "invalid"], ["--ios-device-set", ""],
                    ["--ios-backend", "uikitmac", "--ios-udid", UDID]):
            with contextlib.redirect_stderr(io.StringIO()):
                try:
                    launch(state, *bad)
                except SystemExit as exc:
                    assert exc.code == 2
                else:
                    raise AssertionError(f"accepted {bad}")
    print("ok   explicit device selection and profile overrides")


if __name__ == "__main__":
    main()
