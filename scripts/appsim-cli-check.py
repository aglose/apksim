#!/usr/bin/env python3
"""Checks for scripts/app_targets.py and scripts/appsim.py (bin/appsim). Stdlib only; no simulators needed."""
from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))

import app_targets
import appsim

fails: list[str] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    if cond:
        print(f"ok   {name}")
    else:
        fails.append(f"{name}: {detail}" if detail else name)
        print(f"FAIL {name}: {detail}")


def expect_error(name: str, argv: list[str], needle: str, **kwargs) -> None:
    try:
        got = appsim.plan_dispatch(argv, **kwargs)
        check(name, False, f"expected error containing {needle!r}, got {got!r}")
    except appsim.DispatchError as exc:
        check(name, needle in str(exc), f"got {str(exc)!r}, wanted {needle!r}")


def main() -> int:
    # 1. Extension classification
    for path, want in (
        ("app.apk", "android"),
        ("path/to/App.APKS", "android"),
        ("bundle.xapk", "android"),
        ("bundle.apkm", "android"),
        ("Demo.ipa", "ios"),
        ("Build/Demo.app", "ios"),
        ("Build/Demo.app/", "ios"),
        ("Build/Demo.app.zip", "ios"),
        ("notes.txt", None),
        ("directory", None),
    ):
        got = app_targets.classify_target(path)
        check(f"classify {path}", got == want, f"got {got!r}, want {want!r}")

    # 2. Directory bundle inspection
    with tempfile.TemporaryDirectory() as tmp:
        apk_dir = os.path.join(tmp, "splits")
        os.makedirs(apk_dir)
        open(os.path.join(apk_dir, "base.apk"), "wb").close()
        ios_dir = os.path.join(tmp, "bundle")
        os.makedirs(ios_dir)
        open(os.path.join(ios_dir, "Info.plist"), "wb").close()
        parent_app_dir = os.path.join(tmp, "payload")
        os.makedirs(os.path.join(parent_app_dir, "Demo.app"))
        mixed_dir = os.path.join(tmp, "mixed")
        os.makedirs(os.path.join(mixed_dir, "Demo.app"))
        open(os.path.join(mixed_dir, "base.apk"), "wb").close()

        check("dir with .apk -> android", app_targets.classify_target(apk_dir, inspect_dir=True) == "android")
        check("dir with Info.plist -> ios", app_targets.classify_target(ios_dir, inspect_dir=True) == "ios")
        check("dir with child .app -> ios", app_targets.classify_target(parent_app_dir, inspect_dir=True) == "ios")
        check("dir with both .apk and .app -> None", app_targets.classify_target(mixed_dir, inspect_dir=True) is None)
        check("dir without inspect_dir -> None", app_targets.classify_target(apk_dir, inspect_dir=False) is None)

        # Dispatch with directory targets
        env = {"APKSIM_ANDROID_LAUNCHER": "/fake/apksim", "APKSIM_IOS_LAUNCHER": "/fake/ipasim"}
        kind, cmd = appsim.plan_dispatch(["--headless", apk_dir], repo_root=ROOT, env=env)
        check("dispatch split apk dir -> android", kind == "android" and cmd == ["/fake/apksim", "--headless", apk_dir], repr((kind, cmd)))
        kind, cmd = appsim.plan_dispatch(["--headless", ios_dir], repo_root=ROOT, env=env)
        check("dispatch Info.plist dir -> ios", kind == "ios" and cmd == ["/fake/ipasim", "--headless", ios_dir], repr((kind, cmd)))

    # 3. Single-platform and shared subcommand dispatch
    env = {"APKSIM_ANDROID_LAUNCHER": "/fake/apksim", "APKSIM_IOS_LAUNCHER": "/fake/ipasim"}

    kind, cmd = appsim.plan_dispatch([], repo_root=ROOT, env=env)
    check("no args -> help", kind == "help" and cmd == [])
    kind, cmd = appsim.plan_dispatch(["--help"], repo_root=ROOT, env=env)
    check("--help -> help", kind == "help")
    kind, cmd = appsim.plan_dispatch(["--version"], repo_root=ROOT, env=env)
    check("--version -> version", kind == "version")

    kind, cmd = appsim.plan_dispatch(["--headless", "--control", "7400", "demo.apk"], repo_root=ROOT, env=env)
    check("apk -> android", kind == "android" and cmd == ["/fake/apksim", "--headless", "--control", "7400", "demo.apk"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["--headless", "--ios-backend", "uikitmac", "--location", "-33.87,151.21", "demo.ipa"], repo_root=ROOT, env=env)
    check("ipa -> ios", kind == "ios" and cmd[0] == "/fake/ipasim" and cmd[-1] == "demo.ipa", repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["--headless", "--engine", "art", "demo.apk"], repo_root=ROOT, env=env)
    check("apk with --engine art -> android", kind == "android" and cmd[0] == "/fake/apksim", repr((kind, cmd)))

    # Pair and value options whose argument ends in .app (e.g. Android package names or filenames) must not misclassify as iOS.
    for label, argv in (
        ("-e package com.example.app", ["--instrument", "t.apk", "-e", "package", "com.example.app", "a.apk"]),
        ("--es flavor com.example.app", ["--es", "flavor", "com.example.app", "--engine", "art", "a.apk"]),
        ("--ez flag com.example.app", ["--ez", "flag", "com.example.app", "a.apk"]),
        ("--broadcast com.example.app", ["--broadcast", "com.example.app", "a.apk"]),
        ("--network replay rec.app", ["--network", "replay", "rec.app", "a.apk"]),
        ("--fold / --skin / --trace / --launcher / --glasses", ["--fold", "open", "--skin", "pixel", "--trace", "out.app", "--launcher", "--glasses", "a.apk"]),
    ):
        kind, cmd = appsim.plan_dispatch(argv, repo_root=ROOT, env=env)
        check(f"android arity: {label}", kind == "android" and cmd == ["/fake/apksim", *argv], repr((kind, cmd)))

    # Verify launch-options.tsv arities are loaded completely and accurately.
    tsv_path = os.path.join(ROOT, "apksim", "scripts", "launch-options.tsv")
    arities = appsim.android_option_arities(ROOT)
    expected_map = {"flag": 0, "value": 1, "pair": 2}
    tsv_missing = []
    with open(tsv_path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#") or line.startswith("option\t"):
                continue
            opt, opt_kind = line.split("\t")[:2]
            if opt in appsim.COMMON_FLAGS or opt in appsim.COMMON_VALUES:
                continue
            if arities.get(opt) != expected_map[opt_kind]:
                tsv_missing.append(f"{opt}({opt_kind} -> {arities.get(opt)})")
    check("launch-options.tsv arities loaded", not tsv_missing, repr(tsv_missing))

    # HTTP(S) URL launches route to Android unless the URL path ends in an iOS extension.
    for url in ("https://example.com/app.apk?x=1", "https://example.com/download/123", "http://127.0.0.1:8080/build"):
        kind, cmd = appsim.plan_dispatch(["--headless", url], repo_root=ROOT, env=env)
        check(f"url -> android: {url}", kind == "android" and cmd == ["/fake/apksim", "--headless", url], repr((kind, cmd)))
    kind, cmd = appsim.plan_dispatch(["--headless", "https://example.com/demo.ipa?sig=1"], repo_root=ROOT, env=env)
    check("ipa url not misrouted to android", kind == "ios" and cmd[0] == "/fake/ipasim", repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["both", "--headless", "a.apk", "b.ipa"], repo_root=ROOT, env=env)
    check("both -> launch-both.py", kind == "both" and cmd[1].endswith(os.path.join("scripts", "launch-both.py")) and cmd[2:] == ["--headless", "a.apk", "b.ipa"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["mcp", "--apps", "/tmp/apps"], repo_root=ROOT, env=env)
    check("mcp -> apksim/scripts/mcp.py", kind == "mcp" and cmd[1].endswith(os.path.join("apksim", "scripts", "mcp.py")) and cmd[2:] == ["--apksim", "/fake/apksim", "--apps", "/tmp/apps"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["drive", "7400", "ping"], repo_root=ROOT, env=env)
    check("drive -> scripts/drive.py", kind == "drive" and cmd[1].endswith(os.path.join("scripts", "drive.py")) and cmd[2:] == ["7400", "ping"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["xctest", "--help"], repo_root=ROOT, env=env)
    check("xctest -> ipasim xctest", kind == "ios" and cmd == ["/fake/ipasim", "xctest", "--help"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["compat", "--json", "demo.ipa"], repo_root=ROOT, env=env)
    check("compat ipa -> ipasim compat", kind == "ios" and cmd == ["/fake/ipasim", "compat", "--json", "demo.ipa"], repr((kind, cmd)))

    kind, cmd = appsim.plan_dispatch(["compat", "--json", "--cache", "foo.ipa", "demo.apk"], repo_root=ROOT, env=env)
    check("compat --cache value ignored for routing", kind == "android" and cmd == ["/fake/apksim", "compat", "--json", "--cache", "foo.ipa", "demo.apk"], repr((kind, cmd)))

    for sub in ("serve", "beam", "instrument", "smoke", "os", "avd", "gles", "map", "replay", "config"):
        kind, cmd = appsim.plan_dispatch([sub, "--help"], repo_root=ROOT, env=env)
        check(f"android subcommand {sub}", kind == "android" and cmd == ["/fake/apksim", sub, "--help"], repr((kind, cmd)))

    for flag in ("--stop-standbys", "--train"):
        kind, cmd = appsim.plan_dispatch([flag], repo_root=ROOT, env=env)
        check(f"android top flag {flag}", kind == "android" and cmd == ["/fake/apksim", flag], repr((kind, cmd)))

    # 4. Cross-platform error guards
    expect_error("both targets without `both`", ["--headless", "a.apk", "b.ipa"], "bin/appsim both", repo_root=ROOT, env=env)
    expect_error("ios flag with apk", ["--ios-udid", "1234", "a.apk"], "iOS-only", repo_root=ROOT, env=env)
    expect_error("ios flag=val with apk", ["--ios-backend=coresim", "a.apk"], "iOS-only", repo_root=ROOT, env=env)
    expect_error("android flag with ipa", ["--engine", "art", "b.ipa"], "Android-only", repo_root=ROOT, env=env)
    expect_error("android flag=val with ipa", ["--device=pixel-9", "b.ipa"], "Android-only", repo_root=ROOT, env=env)
    expect_error("mixed flags without target", ["--engine", "art", "--ios-backend", "coresim"], "cannot combine", repo_root=ROOT, env=env)
    expect_error("compat mixed targets", ["compat", "a.apk", "b.ipa"], "cannot mix", repo_root=ROOT, env=env)
    expect_error("unrecognized target", ["--headless", "mystery.bin"], "unrecognized app target", repo_root=ROOT, env=env)
    expect_error("only shared flag, no target", ["--headless"], "no app target", repo_root=ROOT, env=env)

    # 5. Default launcher discovery in this checkout + symlinks in bin/
    default_android = app_targets.find_android_launcher(ROOT, env={})
    default_ios = app_targets.find_ios_launcher(ROOT, env={})
    check("default android launcher -> apksim/apksim", default_android == os.path.realpath(os.path.join(ROOT, "apksim", "apksim")), default_android)
    check("default ios launcher -> ipasim/ipasim", default_ios == os.path.realpath(os.path.join(ROOT, "ipasim", "ipasim")), default_ios)
    check("bin/appsim symlink exists and executable", os.path.islink(os.path.join(ROOT, "bin", "appsim")) and os.access(os.path.join(ROOT, "bin", "appsim"), os.X_OK))
    check("bin/ipasim symlink exists and executable", os.path.islink(os.path.join(ROOT, "bin", "ipasim")) and os.access(os.path.join(ROOT, "bin", "ipasim"), os.X_OK))
    check("APKSIM_LAUNCHER does not hijack appsim single-target dispatch", app_targets.find_android_launcher(ROOT, env={"APKSIM_LAUNCHER": "/fake/appsim"}) == default_android)

    # 6. End-to-end exec via bin/appsim with stub launchers
    with tempfile.TemporaryDirectory() as tmp:
        stub_a = os.path.join(tmp, "stub-apksim")
        stub_i = os.path.join(tmp, "stub-ipasim")
        for path, label in ((stub_a, "android"), (stub_i, "ios")):
            with open(path, "w", encoding="utf-8") as f:
                f.write(
                    "#!/usr/bin/env python3\n"
                    "import json, sys\n"
                    "if sys.argv[1:] == ['--version']:\n"
                    f"    print('{label} stub 0.0.0')\n"
                    "else:\n"
                    f"    print(json.dumps({{'engine': '{label}', 'argv': sys.argv[1:]}}))\n"
                )
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)

        run_env = {**os.environ, "APKSIM_ANDROID_LAUNCHER": stub_a, "APKSIM_IOS_LAUNCHER": stub_i}
        bin_appsim = os.path.join(ROOT, "bin", "appsim")

        r = subprocess.run([bin_appsim, "--headless", "demo.apk"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim apk", r.returncode == 0 and json.loads(r.stdout) == {"engine": "android", "argv": ["--headless", "demo.apk"]}, r.stdout + r.stderr)

        r = subprocess.run([bin_appsim, "--headless", "--ios-backend", "uikitmac", "demo.ipa"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim ipa", r.returncode == 0 and json.loads(r.stdout) == {"engine": "ios", "argv": ["--headless", "--ios-backend", "uikitmac", "demo.ipa"]}, r.stdout + r.stderr)

        r = subprocess.run([bin_appsim, "compat", "--json", "demo.ipa"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim compat ipa", r.returncode == 0 and json.loads(r.stdout) == {"engine": "ios", "argv": ["compat", "--json", "demo.ipa"]}, r.stdout + r.stderr)

        r = subprocess.run([bin_appsim, "compat", "--json", "demo.apk"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim compat apk", r.returncode == 0 and json.loads(r.stdout) == {"engine": "android", "argv": ["compat", "--json", "demo.apk"]}, r.stdout + r.stderr)

        r = subprocess.run([bin_appsim, "--version"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim --version", r.returncode == 0 and "android stub 0.0.0" in r.stdout and "ipasim (available)" in r.stdout, r.stdout + r.stderr)

        r = subprocess.run([bin_appsim, "--help"], capture_output=True, text=True, env=run_env)
        check("exec bin/appsim --help", r.returncode == 0 and "bin/appsim both" in r.stdout and "bin/ipasim" in r.stdout and "must come first" in r.stdout, r.stdout + r.stderr)

        # Invoking bin/appsim via a symlink outside the repository must still resolve the checkout root.
        ext_link = os.path.join(tmp, "appsim")
        os.symlink(bin_appsim, ext_link)
        r = subprocess.run([ext_link, "--version"], capture_output=True, text=True)
        check("external symlink --version resolves repo root", r.returncode == 0 and "apksim (source checkout" in r.stdout and "ipasim (available)" in r.stdout, r.stdout + r.stderr)
        r = subprocess.run([ext_link, "compat", "--json", "demo.apk"], capture_output=True, text=True, env=run_env)
        check("external symlink compat dispatches", r.returncode == 0 and json.loads(r.stdout) == {"engine": "android", "argv": ["compat", "--json", "demo.apk"]}, r.stdout + r.stderr)

        bad_env = {**os.environ, "APKSIM_IOS_LAUNCHER": os.path.join(tmp, "nonexistent")}
        r = subprocess.run([bin_appsim, "demo.ipa"], capture_output=True, text=True, env=bad_env)
        check("missing launcher exits 2", r.returncode == 2 and "missing executable launcher" in r.stderr, r.stderr)

    if fails:
        print(f"\nFAILED ({len(fails)}):\n  " + "\n  ".join(fails), file=sys.stderr)
        return 1
    print("\nappsim-cli-check: ALL PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
