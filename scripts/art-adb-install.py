#!/usr/bin/env python3
"""Exercise signed ART instrumentation installs. Uses disposable keys and an isolated local adb server."""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

import art_jdk


def run(*cmd, timeout=35, ok=True):
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, text=True)
    if ok and proc.returncode:
        raise RuntimeError(f"{cmd[0]} failed ({proc.returncode}) {proc.stdout[-800:]}")
    return proc.stdout


def fixtures(folder, signer):
    source = Path("testapks/manifest-fixture")
    app = source / "manifest-fixture.apk"
    test = source / "manifest-fixture-test.apk"
    for key in ("one", "two"):
        store = folder / (key + ".jks")
        run(art_jdk.tool("keytool"), "-genkeypair", "-alias", "test", "-keystore", store, "-storepass", "fixture",
            "-keypass", "fixture", "-keyalg", "RSA", "-validity", "3", "-dname", "CN=fixture")
        for apk in ([app, test] if key == "one" else [test]):
            run(art_jdk.tool("java"), "-jar", signer, "sign", "--ks", store, "--ks-pass", "pass:fixture",
                "--out", folder / (key + apk.name), apk)
    return folder / ("one" + app.name), folder / ("one" + test.name), folder / ("two" + test.name), test


@contextmanager
def connected(server, log, command):
    with log.open("wb") as stream:
        sim = subprocess.Popen(command, stdout=stream, stderr=subprocess.STDOUT)
    try:
        deadline = time.monotonic() + 25
        while True:
            messages = log.read_text(errors="replace")
            device = re.search(r"adb device on localhost:(\d+)", messages)
            if device and "first-frame" in messages:
                break
            if sim.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError(messages[-1200:])
            time.sleep(0.05)
        target = "127.0.0.1:" + device[1]
        run(*server, "connect", target)
        client = (*server, "-s", target)
        yield sim, client
    finally:
        if sim.poll() is None:
            sim.kill()
            sim.wait(5)
        run(*server, "kill-server", ok=False)


def split_install(launcher, server, folder, signer, app, tests):
    """One target, including the feature, must have the test APK's signer."""
    target = folder / "split"
    target.mkdir()
    shutil.copyfile(app, target / "base.apk")
    manifest = folder / "AndroidManifest.xml"
    manifest.write_text('<manifest package="dev.apksim.manifestfixture" split="feature"><application /></manifest>')
    unsigned = folder / "feature.apk"
    aapt = signer.parent.parent / ("aapt2.exe" if os.name == "nt" else "aapt2")
    run(aapt, "link", "--manifest", manifest, "-o", unsigned)
    for key in ("two", "one"):
        run(art_jdk.tool("java"), "-jar", signer, "sign", "--ks", folder / (key + ".jks"),
            "--ks-pass", "pass:fixture", "--out", target / "feature.apk", unsigned)
        command = [*launcher, "--headless", "--no-network", "--adb", "auto", "--timeout", "60",
                   "--activity", ".LowLauncher", target]
        with connected(server, folder / "split.log", command) as (_, client):
            reply = run(*client, "install", "-t", tests, ok=False)
            if ("Success" if key == "one" else "signature differs") not in reply:
                raise AssertionError(reply)
    print("Signed split target accepted, mismatched feature refused")


def compose_settings(launcher, server, folder, apks):
    command = [*launcher, "--headless", "--no-network", "--timeout", "110", "--adb", "auto",
               "--bluetooth", "off", "--setting", "global:apksim_slot_seed=seeded",
               "--setting", "system:font_scale=1.3", "--build", "model=SimPhone9", apks / "debug/app-debug.apk"]
    with connected(server, folder / "compose.log", command) as (_, client):
        reply = run(*client, "install", "-t", apks / "androidTest/debug/app-debug-androidTest.apk")
        if "Success" not in reply:
            raise AssertionError(reply)
        pkg = "dev.apksim.composeapp"
        methods = ["DeviceIdentityTest#bluetoothOffAtLaunchIsOffBeforeTheApplicationStarts",
                   "DeviceIdentityTest#aBuildFieldGivenAtLaunchIsThereBeforeTheApplicationStarts",
                   "SlotStateTest#c_aSeededSettingIsThereForEveryTest",
                   "SlotStateTest#e_aSeededFontScaleReachesTheTestsActivities"]
        selector = ",".join(pkg + "." + method for method in methods)
        output = run(*client, "shell", "am", "instrument", "-w", "-r", "-e", "class", selector,
                     "-e", "bluetooth", "off", "-e", "settingSeed", "seeded", "-e", "fontSeed", "1.3",
                     "-e", "model", "SimPhone9", pkg + ".test/" + pkg + ".HarnessRunner", timeout=100)
        if output.count("INSTRUMENTATION_STATUS_CODE: 0") != len(methods) or "INSTRUMENTATION_CODE: -1" not in output:
            raise AssertionError(output[-2400:])
        print("Signed adb instrumentation inherited Bluetooth, identity, launch settings and font scale")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jar", type=Path, help="run this jar without the launcher and its Mac sandbox")
    parser.add_argument("--compose-apks", type=Path, help="also test signed Compose debug APKs in the given outputs/apk folder")
    args = parser.parse_args()
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk or not Path(sdk).is_absolute():
        parser.error("set ANDROID_HOME to the SDK's absolute path")
    sdk = Path(sdk)
    signer = sorted(sdk.glob("build-tools/*/lib/apksigner.jar"))[-1]
    adb = sdk / "platform-tools" / ("adb.exe" if os.name == "nt" else "adb")
    with tempfile.TemporaryDirectory(dir="work", prefix="adb tests ") as tmp:
        folder = Path(tmp)
        app, tests, other, unsigned = fixtures(folder, signer)
        log = folder / "log"
        with socket.socket() as reserved:
            reserved.bind(("127.0.0.1", 0))
            port = reserved.getsockname()[1]
        os.environ["ADB_MDNS"] = "0"
        server = (adb, "-P", str(port))
        # On a Mac through the launcher: the installed package, the verifier and the test JVM must work in its sandbox.
        launcher = (["./apksim", "--no-defaults", "--engine", "art"] if sys.platform == "darwin" and not args.jar else
                    [art_jdk.tool("java"), "@art/jvm.options", "-jar", args.jar or "work/art.jar"])
        command = [*launcher, "--headless", "--no-network", "--network-profile", "offline",
                   "--adb", "auto", "--timeout", "110", "--activity", ".LowLauncher", app]
        split_install(launcher, server, folder, signer, app, tests)
        if args.compose_apks:
            compose_settings(launcher, server, folder, args.compose_apks)
        with connected(server, log, command) as (sim, client):
            shell = (*client, "shell")
            component = "dev.apksim.manifestfixture.test/androidx.test.runner.AndroidJUnitRunner"
            for bad in [unsigned, other, app]:
                reply = run(*client, "install", "-t", bad, ok=False)
                if "Success" in reply or run(*shell, "pm", "list", "instrumentation").strip():
                    raise AssertionError(reply)
            reply = run(*client, "install", "-t", tests)
            if "Success" not in reply or component not in run(*shell, "pm", "list", "instrumentation"):
                raise AssertionError(reply)
            pkg, test_pkg = "dev.apksim.manifestfixture", component.split("/")[0]
            test_path = "/data/app/" + test_pkg + "/base.apk"
            if run(*shell, "pm", "path", "--user", "0", test_pkg).strip() != "package:" + test_path:
                raise AssertionError("missing test path")
            if (test_path + "=" + component not in run(*shell, "cmd", "package", "list", "instrumentation", "-f", pkg)
                    or run(*shell, "pm", "list", "instrumentation", "other").strip()):
                raise AssertionError("instrumentation target filter")
            run(*shell, "mkdir", "-p", "/sdcard/adb")
            run(*client, "push", tests, "/sdcard/adb/test.apk")
            if "Success" not in run(*shell, "pm", "install", "--user", "0", "-r", "-t", "/sdcard/adb/test.apk"):
                raise AssertionError("shared storage install")
            reply = run(*client, "install", "--no-streaming", "-r", "-t", tests)
            if "Success" not in reply or run(*shell, "ls", "/data/local/tmp").strip():
                raise AssertionError("staged install or cleanup failed: " + reply)
            rejected = run(*client, "install", "--no-streaming", "-r", "-t", other, ok=False)
            if "Success" in rejected or run(*shell, "ls", "/data/local/tmp").strip():
                raise AssertionError("staged signature rejection or cleanup failed: " + rejected)
            staged = "/data/local/tmp/example,1.apk"
            run(*client, "push", tests, staged)
            run(*client, "pull", staged, folder / "pulled.apk")
            if (folder / "pulled.apk").read_bytes() != tests.read_bytes():
                raise AssertionError("scratch transfer")
            run(*shell, "rm", staged)
            # Failed replacements must leave the original test package and runner intact.
            for bad in [other, app]:
                reply = run(*client, "install", "-r", "-t", bad, ok=False)
                if "Success" in reply or component not in run(*shell, "pm", "list", "instrumentation"):
                    raise AssertionError(reply)
            for command in [("pm", "install", "--user", "10", "-r", "-t", "/sdcard/adb/test.apk"),
                            ("pm", "uninstall", "--user", "10", test_pkg),
                            ("am", "instrument", "-w", "--user", "10", component),
                            ("am", "start", "-n", pkg + "/.Main"),
                            ("svc", "wifi", "bogus"), ("cmd", "phone", "data", "bogus"),
                            ("am", "instrument", "-w", "wrong/Runner"),
                            ("am", "instrument", "-w", "--bad", component),
                            ("pm", "install", "-g", "/sdcard/not-installed.apk")]:
                if "error:" not in run(*shell, *command, ok=False):
                    raise AssertionError(command)
            run(*shell, "rm", "-f", "/sdcard/adb/test.apk")
            method = "dev.apksim.manifestfixture.InstallFactsTest#theApplicationNamesItsProcess"
            output = run(*shell, "am", "instrument", "-w", "-r", "-e", "class", method, component)
            if "OK (1 test)" not in output or "INSTRUMENTATION_CODE: -1" not in output or "INSTRUMENTATION_STATUS_CODE: 0" not in output:
                raise AssertionError(output[-1200:])
            short = run(*shell, "am", "instrument", "-w", "--user", "current", "-e", "class", method, test_pkg)
            if "OK (1 test)" not in short:
                raise AssertionError(short[-1200:])
            broken = run(*shell, "am", "instrument", "-w", "-r", "-e", "class", method,
                         "-e", "listener", "no.such.Listener", component, ok=False)
            if ("OK (" in broken or "INSTRUMENTATION_CODE: -1" in broken or "INSTRUMENTATION_CODE: 0" not in broken
                    or "runner or listener failure" not in broken or "error:" not in broken):
                raise AssertionError(broken[-1200:])
            if "LowLauncher" not in run(*shell, "apksim", "activity"):
                raise AssertionError("live app changed")
            run(*shell, "pm", "uninstall", "--user", "0", test_pkg)
            if run(*shell, "pm", "list", "instrumentation").strip() or "error:" not in run(*shell, "pm", "path", test_pkg, ok=False):
                raise AssertionError("uninstall failed")
            run(*shell, "svc", "wifi", "disable")
            run(*shell, "cmd", "phone", "data", "disable")
            if "wifi off" not in run(*shell, "cmd", "wifi", "status"):
                raise AssertionError("Wi-Fi still enabled")
            run(*shell, "cmd", "uimode", "night", "yes")
            run(*shell, "cmd", "uimode", "night", "no")
            raw = subprocess.check_output([*client, "exec-out", "screencap"], timeout=15)
            width, height, fmt, space = struct.unpack_from("<4I", raw)
            if fmt != 1 or space != 0 or len(raw) != 16 + 4 * width * height:
                raise AssertionError("raw screen capture")
            # The exported launcher alias starts Main, which calls finishAndRemoveTask itself.
            run(*shell, "input", "keyevent", "HOME")
            reply = run(*shell, "am", "start", "-W", pkg)
            if "Status: ok" not in reply or "Activity: " + pkg + "/" not in reply:
                raise AssertionError(reply)
            # Main is above LowLauncher. finishAndRemoveTask on a non-root finishes just Main.
            deadline = time.monotonic() + 10
            while True:
                messages = log.read_text(errors="replace")
                if ("started=Main injected as .Alias for .Alias" in messages and "done=true" in messages
                        and "LowLauncher" in run(*shell, "apksim", "activity")):
                    break
                if sim.poll() is not None or time.monotonic() >= deadline:
                    raise AssertionError(messages[-1000:])
                time.sleep(0.05)
            run(*shell, "apksim", "quit")
            if sim.wait(10) != 0:
                raise AssertionError(log.read_text(errors="replace")[-500:])
            print("Signed adb install, refusals, isolated instrumentation, uninstall, radio, raw capture and launcher passed")


if __name__ == "__main__":
    main()
