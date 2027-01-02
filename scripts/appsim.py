#!/usr/bin/env python3
"""Unified source-checkout dispatcher for Android (apksim) and iOS (ipasim).

Routes single-platform launches by target type (.apk/.apks/.xapk/.apkm -> apksim,
.ipa/.app/.app.zip -> ipasim), dispatches shared commands (`both`, `mcp`, `drive`, `compat`),
and keeps both underlying simulators and their build/runtime trees independent.
"""
from __future__ import annotations

import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
if os.path.join(ROOT, "scripts") not in sys.path:
    sys.path.insert(0, os.path.join(ROOT, "scripts"))

import app_targets

ANDROID_SUBCOMMANDS = {
    "avd",
    "beam",
    "config",
    "emulator",
    "finder",
    "gles",
    "inspect",
    "instrument",
    "layout",
    "maestro",
    "map",
    "map-images",
    "os",
    "rec",
    "replay",
    "report",
    "serve",
    "skin",
    "smoke",
    "use",
}

ANDROID_TOP_FLAGS = {
    "--after-crash",
    "--build-apk-aot",
    "--crash-summary",
    "--stop-standbys",
    "--train",
}

# Options accepted by both launchers (or handled identically on single-target launches).
COMMON_FLAGS = set(app_targets.SHARED_FLAGS) | {"-h", "--help"}
COMMON_VALUES = set(app_targets.SHARED_VALUES) | {"--control", "--shot"}

# Android-only launcher options not listed in apksim/scripts/launch-options.tsv (e.g. saved-options pre-pass).
EXTRA_ANDROID_OPTIONS: dict[str, int] = {
    "--config": 1,
    "--config-file": 1,
    "--no-defaults": 0,
}

# Fallback Android-only arities used only when apksim/scripts/launch-options.tsv is absent.
FALLBACK_ANDROID_OPTIONS: dict[str, int] = {
    **{opt: 0 for opt in app_targets.BOTH_ANDROID_FLAGS},
    **{opt: 1 for opt in app_targets.BOTH_ANDROID_VALUES},
    "-e": 2,
    "--es": 2,
    "--ez": 2,
    "--network": 2,
    "--broadcast": 1,
    "--instrument": 1,
    "--plugin": 1,
    "--gles": 1,
    "--ble": 1,
    "--health": 1,
    "--sensor": 1,
    "--mic": 1,
    "--device-profile": 1,
    "--header": 1,
    "--processes": 1,
    "--renderer": 1,
    "--no-native": 0,
    "--translate-arm64": 0,
    "--allow-native": 0,
    "--glasses": 0,
    "--launcher": 0,
    "--fold": 1,
    "--skin": 1,
    "--trace": 1,
    **EXTRA_ANDROID_OPTIONS,
}

IOS_ONLY_VALUES = set(app_targets.IOS_VALUES)
COMPAT_VALUE_FLAGS = {"--cache"}
_TSV_ARITY = {"flag": 0, "value": 1, "pair": 2}
_TSV_CACHE: dict[str, dict[str, int]] = {}


class DispatchError(Exception):
    def __init__(self, message: str, code: int = 2):
        super().__init__(message)
        self.code = code


def android_option_arities(repo_root: str = ROOT) -> dict[str, int]:
    """Return {option: arg_count} for Android-only options, loaded from apksim/scripts/launch-options.tsv."""
    cached = _TSV_CACHE.get(repo_root)
    if cached is not None:
        return cached
    tsv = os.path.join(repo_root, "apksim", "scripts", "launch-options.tsv")
    if not os.path.isfile(tsv):
        return dict(FALLBACK_ANDROID_OPTIONS)
    arities: dict[str, int] = dict(EXTRA_ANDROID_OPTIONS)
    with open(tsv, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#") or line.startswith("option\t"):
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            opt, kind = parts[0], parts[1]
            if opt in COMMON_FLAGS or opt in COMMON_VALUES:
                continue
            arity = _TSV_ARITY.get(kind)
            if arity is not None:
                arities[opt] = arity
    _TSV_CACHE[repo_root] = arities
    return arities


def usage() -> str:
    return (
        "Usage:\n"
        "  bin/appsim [options] APP.apk               Run an Android APK or http(s):// APK URL (apksim/apksim)\n"
        "  bin/appsim [options] APP.ipa|APP.app       Run an iOS build (ipasim/ipasim)\n"
        "  bin/appsim both [options] APP.apk APP.ipa  Run Android and iOS together (scripts/launch-both.py)\n"
        "  bin/appsim mcp [options]                   Start the dual-platform MCP server\n"
        "  bin/appsim compat [options] APP            Check APK or IPA/APP compatibility without launching\n"
        "  bin/appsim drive PORT CMD...               Send control commands to a running Android or iOS simulator\n"
        "  bin/appsim xctest [options]                Run iOS Xcode tests via ipasim\n"
        "  bin/appsim <android-cmd> ...               Forward Android subcommands (serve, beam, instrument, smoke, ...)\n"
        "  bin/appsim --version | --help\n\n"
        "Subcommands (both, mcp, compat, drive, xctest, serve, ...) must come first, before options.\n"
        "Both simulators stay independent under apksim/ (bin/apksim) and ipasim/ (bin/ipasim).\n"
    )


def _split_opt(arg: str) -> tuple[str, bool]:
    if arg.startswith("--") and "=" in arg:
        return arg.split("=", 1)[0], True
    return arg, False


def _plan_compat(rest: list[str], android_launcher: str, ios_launcher: str) -> tuple[str, list[str]]:
    kinds: set[str] = set()
    i = 0
    end_opts = False
    while i < len(rest):
        a = rest[i]
        if not end_opts and a == "--":
            end_opts = True
            i += 1
            continue
        if not end_opts and a.startswith("-"):
            opt, has_eq = _split_opt(a)
            if opt in COMPAT_VALUE_FLAGS and not has_eq:
                i += 2
            else:
                i += 1
            continue
        kind = app_targets.classify_target(a, inspect_dir=True)
        if kind:
            kinds.add(kind)
        i += 1
    if "android" in kinds and "ios" in kinds:
        raise DispatchError("compat cannot mix Android and iOS targets in one command; run compat per platform")
    if "ios" in kinds:
        return "ios", [ios_launcher, "compat", *rest]
    return "android", [android_launcher, "compat", *rest]


def plan_dispatch(
    argv: list[str],
    *,
    repo_root: str = ROOT,
    env: dict[str, str] | None = None,
    python_exe: str = sys.executable,
) -> tuple[str, list[str]]:
    """Return (route_kind, exec_argv) for an appsim invocation, or raise DispatchError."""
    if not argv or argv[0] in ("-h", "--help", "help"):
        return "help", []
    if argv == ["--version"]:
        return "version", []

    android_launcher = app_targets.find_android_launcher(repo_root, env)
    ios_launcher = app_targets.find_ios_launcher(repo_root, env)
    first = argv[0]

    if first == "both":
        return "both", [python_exe, os.path.join(repo_root, "scripts", "launch-both.py"), *argv[1:]]
    if first == "mcp":
        return "mcp", [python_exe, os.path.join(repo_root, "apksim", "scripts", "mcp.py"), "--apksim", android_launcher, *argv[1:]]
    if first == "drive":
        return "drive", [python_exe, os.path.join(repo_root, "scripts", "drive.py"), *argv[1:]]
    if first == "xctest":
        return "ios", [ios_launcher, "xctest", *argv[1:]]
    if first == "compat":
        return _plan_compat(argv[1:], android_launcher, ios_launcher)
    if first in ANDROID_SUBCOMMANDS or first in ANDROID_TOP_FLAGS:
        return "android", [android_launcher, *argv]

    android_arities = android_option_arities(repo_root)
    ios_opts: list[str] = []
    android_opts: list[str] = []
    targets: list[tuple[str, str | None]] = []

    i = 0
    end_opts = False
    while i < len(argv):
        a = argv[i]
        if not end_opts and a == "--":
            end_opts = True
            i += 1
            continue
        if not end_opts and a.startswith("-"):
            opt, has_eq = _split_opt(a)
            if opt in IOS_ONLY_VALUES or opt.startswith("--ios-"):
                ios_opts.append(opt)
                i += 1 if has_eq else 2
                continue
            if opt in android_arities:
                android_opts.append(opt)
                arity = android_arities[opt]
                i += 1 + (max(0, arity - 1) if has_eq else arity)
                continue
            if opt in COMMON_FLAGS:
                i += 1
                continue
            if opt in COMMON_VALUES:
                i += 1 if has_eq else 2
                continue
            # Unknown option: preserve it and skip an obvious non-target value if present.
            if (
                not has_eq
                and i + 1 < len(argv)
                and not argv[i + 1].startswith("-")
                and app_targets.classify_target(argv[i + 1], inspect_dir=True, allow_url=True) is None
            ):
                if i + 2 < len(argv):
                    i += 2
                    continue
            i += 1
            continue

        targets.append((a, app_targets.classify_target(a, inspect_dir=True, allow_url=True)))
        i += 1

    detected_kinds = {kind for _, kind in targets if kind is not None}
    if "android" in detected_kinds and "ios" in detected_kinds:
        raise DispatchError(
            "got both Android and iOS targets; use `bin/appsim both APP.apk APP.ipa` to run them together"
        )
    if "ios" in detected_kinds:
        if android_opts:
            raise DispatchError(f"Android-only option(s) cannot be used with an iOS target: {', '.join(dict.fromkeys(android_opts))}")
        return "ios", [ios_launcher, *argv]
    if "android" in detected_kinds:
        if ios_opts:
            raise DispatchError(f"iOS-only option(s) cannot be used with an Android target: {', '.join(dict.fromkeys(ios_opts))}")
        return "android", [android_launcher, *argv]

    if ios_opts and android_opts:
        raise DispatchError(
            f"cannot combine Android-only ({', '.join(dict.fromkeys(android_opts))}) and iOS-only ({', '.join(dict.fromkeys(ios_opts))}) options"
        )
    if ios_opts:
        return "ios", [ios_launcher, *argv]
    if android_opts:
        return "android", [android_launcher, *argv]

    if targets:
        names = ", ".join(path for path, _ in targets)
        raise DispatchError(
            f"unrecognized app target: {names} (expected Android .apk/.apks/.xapk/.apkm or http(s):// URL, iOS .ipa/.app/.app.zip, or run `bin/appsim --help`)"
        )
    raise DispatchError("no app target or subcommand given (run `bin/appsim --help`)")


def print_version(repo_root: str = ROOT, env: dict[str, str] | None = None) -> int:
    android_launcher = app_targets.find_android_launcher(repo_root, env)
    ios_launcher = app_targets.find_ios_launcher(repo_root, env)
    android_ver = "missing"
    if os.path.isfile(android_launcher) and os.access(android_launcher, os.X_OK):
        r = subprocess.run([android_launcher, "--version"], capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            android_ver = r.stdout.strip()
    ios_state = "available" if (os.path.isfile(ios_launcher) and os.access(ios_launcher, os.X_OK)) else "missing"
    sys.stdout.write(f"appsim (source checkout {repo_root})\n  android: {android_ver}\n  ios:     ipasim ({ios_state})\n")
    return 0


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    try:
        kind, cmd = plan_dispatch(args)
    except DispatchError as exc:
        sys.stderr.write(f"appsim: {exc}\n")
        return exc.code

    if kind == "help":
        sys.stdout.write(usage())
        return 0
    if kind == "version":
        return print_version()

    target_exe = cmd[0]
    if not os.path.isfile(target_exe) or not os.access(target_exe, os.X_OK):
        sys.stderr.write(f"appsim: missing executable launcher: {target_exe}\n")
        return 2
    os.execv(target_exe, cmd)
    return 127


if __name__ == "__main__":
    raise SystemExit(main())
