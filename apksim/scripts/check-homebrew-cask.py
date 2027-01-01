#!/usr/bin/env python3
"""Verify scripts/render-cask.py renders valid, consistent Homebrew casks for apksim, appsim, and ipasim."""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RENDER = ROOT / "scripts/render-cask.py"
VERSION = "1.2.3"
SHA = "a" * 64
ALL_CASKS = ("apksim", "appsim", "ipasim")


def main() -> int:
    ruby = shutil.which("ruby")
    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        for cask in ALL_CASKS:
            out_file = td_path / f"{cask}.rb"
            subprocess.run(
                [sys.executable, str(RENDER), "--cask", cask, "--version", VERSION, "--sha256", SHA, "--out", str(out_file)],
                check=True,
            )
            body = out_file.read_text(encoding="utf-8")
            assert f'cask "{cask}" do' in body, f"{cask}: missing cask header"
            assert f'version "{VERSION}"' in body, f"{cask}: missing version"
            assert f'sha256 "{SHA}"' in body, f"{cask}: missing sha256"
            assert "@VERSION@" not in body and "@SHA256@" not in body and "@CASK@" not in body, f"{cask}: unreplaced placeholder"
            assert 'binary "apksim-#{version}-macos-arm64/apksim"' in body, f"{cask}: missing apksim binary"
            assert 'binary "apksim-#{version}-macos-arm64/apksim", target: "appsim"' in body, f"{cask}: missing appsim target"
            assert 'binary "apksim-#{version}-macos-arm64/apksim", target: "ipasim"' in body, f"{cask}: missing ipasim target"
            others = [c for c in ALL_CASKS if c != cask]
            for other in others:
                assert f'"{other}"' in body.split("conflicts_with cask:")[1].splitlines()[0], (
                    f"{cask}: missing conflict with {other}"
                )
            assert f'"{cask}"' not in body.split("conflicts_with cask:")[1].splitlines()[0], (
                f"{cask}: must not conflict with itself"
            )
            if ruby:
                subprocess.run([ruby, "-c", str(out_file)], check=True, stdout=subprocess.DEVNULL)
            print(f"ok   {cask}.rb")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
