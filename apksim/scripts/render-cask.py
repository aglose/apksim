#!/usr/bin/env python3
"""Render Homebrew cask definitions (apksim, appsim, ipasim) from packaging/homebrew/apksim.rb.

All three casks point at the same signed archive and checksum, expose all three commands
(`apksim`, `appsim`, `ipasim`), and declare `conflicts_with cask:` for the other two so
only one cask owns the binary links at a time.
"""
import argparse
import re
import sys
from pathlib import Path

CASKS = {
    "apksim": {
        "name": "apksim",
        "desc": "Simulator for running and testing Android apps",
        "homepage": "https://apksim.dev/",
        "conflicts": ["appsim", "ipasim"],
    },
    "appsim": {
        "name": "appsim",
        "desc": "Simulator for running and testing mobile apps",
        "homepage": "https://apksim.dev/",
        "conflicts": ["apksim", "ipasim"],
    },
    "ipasim": {
        "name": "ipasim",
        "desc": "Simulator for running and testing mobile apps",
        "homepage": "https://apksim.dev/",
        "conflicts": ["appsim", "apksim"],
    },
}

VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


def render_cask(template: str, cask: str, version: str, sha256: str) -> str:
    if cask not in CASKS:
        raise ValueError(f"unknown cask {cask!r}; expected one of {', '.join(CASKS)}")
    if not VERSION_RE.match(version):
        raise ValueError(f"invalid version {version!r}")
    if not SHA256_RE.match(sha256):
        raise ValueError(f"invalid sha256 {sha256!r}")

    meta = CASKS[cask]
    out = template.replace("@VERSION@", version).replace("@SHA256@", sha256).replace("@CASK@", cask)
    out = re.sub(r'^cask "apksim" do$', f'cask "{cask}" do', out, count=1, flags=re.M)
    out = re.sub(r'^  name "apksim"$', f'  name "{meta["name"]}"', out, count=1, flags=re.M)
    out = re.sub(r'^  desc ".*"$', f'  desc "{meta["desc"]}"', out, count=1, flags=re.M)
    out = re.sub(r'^  homepage ".*"$', f'  homepage "{meta["homepage"]}"', out, count=1, flags=re.M)
    conflicts_ruby = ", ".join(f'"{c}"' for c in meta["conflicts"])
    out = re.sub(
        r'^  conflicts_with cask: \[.*\]$',
        f"  conflicts_with cask: [{conflicts_ruby}]",
        out,
        count=1,
        flags=re.M,
    )
    if "@VERSION@" in out or "@SHA256@" in out or "@CASK@" in out:
        raise ValueError("unreplaced placeholders remain in rendered cask")
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--cask", choices=tuple(CASKS), default="apksim")
    ap.add_argument("--version", required=True)
    ap.add_argument("--sha256", required=True)
    ap.add_argument(
        "--template",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "packaging/homebrew/apksim.rb",
    )
    ap.add_argument("--out", type=Path, help="Write rendered cask to file instead of stdout")
    args = ap.parse_args(argv)

    rendered = render_cask(args.template.read_text(encoding="utf-8"), args.cask, args.version, args.sha256)
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(rendered, encoding="utf-8")
    else:
        sys.stdout.write(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
