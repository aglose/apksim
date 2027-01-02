#!/usr/bin/env python3
"""Exercise the standalone DEX VM, both launchers and optionally the existing idle footprint budget.

Run scripts/build-art.sh or scripts/build-art.ps1 first. --compare N needs a working default Linux or Mac runtime.
"""
import argparse
import gzip
import hashlib
import http.server
import json
import os
import platform
from pathlib import Path
import re
import runpy
import shutil
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
from unittest import mock

import art_jdk
from art_plugin_check import check_framework_calls, check_guest_plugins, check_plugins, check_wear_manager

ROOT = Path(__file__).resolve().parents[1]
JAR = ROOT / "work/art.jar"
FOCUS = ROOT / "testapks/focus-fixture/focus-fixture.apk"
KEYBOARD = ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk"
LOCALE = ROOT / "testapks/locale-fixture/locale-fixture.apk"
COMPOSE = ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"


def check(condition, detail):
    if not condition:
        raise AssertionError(detail)


def native_drivers(tmp):
    """Check launch arguments without timing the machine or starting the sample's Phoenix helper."""
    corpus = runpy.run_path(str(ROOT / "scripts/art-corpus.py"))
    arm = ROOT / "testapks/arm64-fixture/arm64-fixture.apk"
    with mock.patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, stderr="")) as run:
        for trusted in (False, True):
            corpus["launch"]("java", arm, None, trusted)
            cmd = run.call_args.args[0]
            check(("--no-native" in cmd) != trusted and ("--translate-arm64" in cmd) == trusted
                  and "--no-network" in cmd and "--allow-native" not in cmd, cmd)
    with mock.patch.object(subprocess, "Popen") as start:
        start.return_value.poll.return_value = 1
        corpus["phoenix"]("java")
        cmd = start.call_args.args[0]
        check("--no-native" in cmd and "--no-network" in cmd, cmd)

    check(art_jdk.native_heap(arm, []), "Windows runner missed automatic ARM64")
    check(not art_jdk.native_heap(arm, ["--no-native"]), "disabled ARM64 still selects native heap")
    check(not art_jdk.native_heap(FOCUS, []), "Java-only fixture selected native heap")
    for flag in ("--allow-native", "--translate-arm64"):
        check(art_jdk.native_heap(FOCUS, [flag]), flag)
    if os.name == "nt":
        return  # No standby client.
    heavy = []
    for entry in ("lib/arm64-v8a/libflutter.so", "assets/index.android.bundle"):
        apk = tmp / (Path(entry).name + ".apk")
        with zipfile.ZipFile(apk, "w") as z:
            z.writestr("lib/arm64-v8a/libsample.so", b"")
            z.writestr(entry, b"")
        heavy.append(apk)
    # The launcher also has to reject an unexpected cold fallback, even when a standby looked ready.
    result = subprocess.run([ROOT / "apksim", "--engine", "art", "--headless", "--no-network", "--exit-after-first-frame", FOCUS],
                            env=dict(os.environ, APKSIM_ART_REQUIRE_WARM="1", APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1"),
                            capture_output=True, timeout=30)
    check(result.returncode == 1 and b"did not reach a standby" in result.stderr, result.stderr)
    sock = tmp / "standby"
    sock.touch()
    (tmp / "standby.log").write_text("standby: ready")
    flags = []

    def client(cmd, **kwargs):
        if cmd[1] == "sock":
            flags.append(cmd[-1])
            return subprocess.CompletedProcess(cmd, 0, stdout=str(sock))
        check(kwargs["env"].get("APKSIM_ART_REQUIRE_WARM") == "1", cmd)
        return subprocess.CompletedProcess(cmd, 0, stderr="first-frame 1 ms")

    # Only the two light APKs can run warm. Explicit --warm must fail for each of the other two.
    argv = ["bench.py", "--engine", "art", "--headless", "--warm", "1", *map(str, [FOCUS, arm, *heavy])]
    with mock.patch.object(sys, "argv", argv), mock.patch.object(subprocess, "run", client), \
            mock.patch.object(time, "sleep"), mock.patch.object(os.path, "exists", return_value=True), mock.patch("builtins.print"):
        try:
            runpy.run_path(str(ROOT / "scripts/bench.py"))
        except SystemExit as exit:
            check(exit.code == 1 and flags == ["an", "anj"], (exit.code, flags))
        else:
            raise AssertionError("bench.py did not report its status")


def font_test_env(tmp):
    """Give a minimal Linux runner fallback fonts for the Java2D text tests."""
    runtime = next((ROOT / "work/lib").glob("nativeruntime-dist-compat-*.jar"), None)
    if sys.platform != "linux" or runtime is None:
        return None
    # The runtime build already downloaded these Android fonts. Only the text tests see them.
    with zipfile.ZipFile(runtime) as jar:
        for name in ("NotoSansCJK-Regular.ttc", "NotoSansDevanagari-Regular.ttf", "NotoSansThai-Regular.ttf",
                     "NotoNaskhArabic-Regular.ttf", "NotoSansHebrew-Regular.ttf"):
            jar.extract("fonts/" + name, tmp)
    config = tmp / "fonts.conf"
    config.write_text('<fontconfig><include>/etc/fonts/fonts.conf</include><dir prefix="relative">fonts</dir></fontconfig>')
    return dict(os.environ, FONTCONFIG_FILE=str(config.resolve()))


def test_jar(tmp):
    with zipfile.ZipFile(JAR) as jar:
        # The standalone build must use the reviewed Google Maven artifact, even without an SDK.
        apksig = jar.read("dev/apksim/art/apksig.jar")
        check(hashlib.sha256(apksig).hexdigest() == "562cd0a88890960d2ece48e116c61f12872222f1dcc306890799382bc019b201",
              "expected com.android.tools.build:apksig:9.1.1")
        sqlite = "dev/apksim/art/Sqlite.class" in jar.namelist()
        angle = sys.platform == "darwin" and "dev/apksim/art/Angle.class" in jar.namelist()
        # Android exposes these XML implementation names through the public JAXP factories.
        # Only admit our own classes and their nested classes under org/.
        xml = "org/apache/harmony/xml/"
        adapters = {path.relative_to(ROOT / "art/src").with_suffix("").as_posix()
                    for path in (ROOT / "art/src" / xml).rglob("*.java")}
        for name in jar.namelist():
            adapter = (name.endswith("/") and (xml.startswith(name) or name.startswith(xml))
                       or name.endswith(".class") and name[:-6].split("$", 1)[0] in adapters)
            check(name.startswith(("META-INF/", "dev/")) or adapter, name)
            check("Translator" not in name and "robolectric" not in name, name)
    java, javac = art_jdk.tool("java"), art_jdk.tool("javac")
    sources = list((ROOT / "art/test").rglob("*.java"))
    subprocess.run([javac, "--release", "17", "-encoding", "UTF-8", "-cp", JAR, "-d", tmp, *sources], check=True)
    tests = ["ArmCpuTest", "ArmLoopTest", "ArmHotTest", "ArmCallsTest", "ArmElfTest", "ArmJniTest", "StartupApiTest", "FrameworkCompatibilityTest", "InterpreterTest", "RollbackTest", "VmTest", "FrameworkTest", "GuestFilesTest", "SplitPackageTest", "JdkZonesTest", "ResourcesTest", "ThreadTest", "ArmDetachedTest", "ArmUnixTest", "ArmSignalFdTest", "GraphicsTest", "EglMappingTest", "TextTest"]
    tests += ["RecoveryTest", "VerifiedApkTest"]
    tests += ["RegionTest", "IdleTrimTest", "HeapPagesTest", "ClassArchiveTest", "StatsTest"]
    tests += ["ArtMovieTest", "MovieFramesTest", "SurfaceMovieTest"]
    tests.append("FontsTest")
    tests += ["HostCodeTest", "DexIndexTest", "GapsTest"]
    tests += ["AdbTest", "DataSlotTest", "ParcelDescriptorTest", "DescriptorChannelTest", "DescriptorStatusTest", "ArtPipeTransferTest", "ParcelRoundTripTest", "GuestDexTest", "NativeActivityTest", "NativeInputTest", "InstrumentationTest"]
    tests.append("FaultsTest")
    tests += ["UnsafeTest", "HeaderTest", "LocalSharingTest"]
    tests.append("SoundTest")
    tests += ["JobsTest", "WifiTest", "TelephonyTest", "DevicePolicyTest", "BiometricsTest", "BluetoothTest", "HarReplayTest", "TrafficProfileTest", "GuestNetworkParityTest",
              "GuestTransportTest", "GuestHttpCallbacksTest"]
    tests += ["BlobsTest", "ContactKeysTest", "SdkSandboxTest", "AdServicesTest", "DeviceServicesTest", "NativeParityTest"]
    tests += ["LocationTest", "VibrationsTest", "WallpaperTest", "NotificationPolicyTest", "SensorControlsTest", "ShortcutTest", "CameraTest"]
    tests += ["MediaSessionTest", "MediaSamplesTest", "MediaCodecParityTest", "AudioMediaParityTest"]
    tests.append("LooperTest")
    tests += ["FramePacingTest", "GpuTest"]
    ffmpeg = os.environ.get("APKSIM_TEST_ART_FFMPEG")
    if ffmpeg:
        # A jar without an adjacent runtime directory selects the portable codec even on a Mac.
        portable = tmp / "portable"
        portable.mkdir()
        standalone = portable / JAR.name
        shutil.copyfile(JAR, standalone)
        # The Mac job requires libopus. Some distributions omit libx264 or individual AAC codecs.
        def codecs(kind):
            result = subprocess.run([ffmpeg, "-hide_banner", kind], capture_output=True, text=True,
                                    errors="replace", timeout=10, check=True)
            return set(re.findall(r"^\s*[AV]\S+\s+(\S+)", result.stdout, re.M))

        encoders = codecs("-encoders")
        required = ["-Dapksim.test.requirePipeOpus=true"]
        if "aac" in encoders and "aac" in codecs("-decoders"):
            required.append("-Dapksim.test.requirePipeAac=true")
        if "libx264" in encoders:
            required.append("-Dapksim.test.requirePipeAvc=true")
        for test in ("MediaCodecParityTest", "MediaSamplesTest", "AudioMediaParityTest"):
            subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", *required,
                            "-cp", os.pathsep.join(map(str, [standalone, tmp])), "dev.apksim.art." + test],
                           env=dict(os.environ, APKSIM_ART_FFMPEG=ffmpeg), check=True, timeout=90)
    if angle:
        # Match the launcher's library search and keep the software GraphicsTest as well.
        metal = os.environ.get("APKSIM_TEST_ART_METAL")
        if metal != "0":
            opts = ["-Dapksim.gles.dir=" + os.environ.get("APKSIM_GLES_DIR", ""),
                    f"-Dapksim.runtime={ROOT / 'work/runtime'}",
                    f"-Dapksim.gles.installed={Path.home() / '.apksim-versions/gles'}",
                    "-Dapksim.gles.sdk=" + (os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT", ""))]
            if metal == "1":
                opts.append("-Dgles.required=true")
            for test in ("GlesTest", "GraphicsTest"):
                subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", "-Dapksim.art.renderer=METAL",
                                *opts, "-cp", os.pathsep.join(map(str, [JAR, tmp])), "dev.apksim.art." + test],
                               check=True, timeout=90)
            for fault in ("surface", "lost"):  # Each way back to software needs a process of its own: a failure stays.
                subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", *opts,
                                "-cp", os.pathsep.join(map(str, [JAR, tmp])), "dev.apksim.art.GlesTest", fault],
                               check=True, timeout=90)
        else:
            print("No Metal device, testing software GLES fallback only")
        subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", "-cp", os.pathsep.join(map(str, [JAR, tmp])),
                        "dev.apksim.art.GlesTest", "open"], check=True, timeout=90)
    if sys.platform == "win32" and sqlite:  # Both foreign function adapters are built on JDK 22+.
        tests.append("WindowsPdfTest")
    tests += ["WindowsTest", "InputEventTest", "DeviceStateTest", "DeviceSettingsTest", "BuildPropertiesTest", "WindowChromeParityTest", "LauncherTest", "BrowserProviderTest", "WebControllersTest", "WebOnlineTest"]
    if os.environ.get("APKSIM_TEST_ART_WEBVIEW") == "1":
        tests.append("WebViewTest")
    tests.append("StatesTest")
    tests += ["ShaderTest", "BitmapTest", "DrawingTest", "MeasuresTest", "PlatformDrawablesTest", "ScratchTest"]
    tests += ["RouteTest", "ClassBytesTest", "StartupConformanceTest", "ToolingParityTest"]
    if COMPOSE.exists():
        tests.append("TimerTest")
    if sqlite:
        tests += ["DatabaseTest", "JavaCoreTest"]
        if COMPOSE.exists():
            tests.append("ComposeTest")
    font_env = font_test_env(tmp)
    for test in tests:
        required = ["-Dgpu.required=true"] if test == "GpuTest" and os.environ.get("APKSIM_TEST_ART_METAL") == "1" else []
        extra = [COMPOSE] if test in ("FrameworkTest", "GuestFilesTest", "ComposeTest", "TimerTest", "DatabaseTest", "DexIndexTest") and COMPOSE.exists() else []
        subprocess.run([java, "@art/jvm.options", *required, "-Djava.awt.headless=true", "-cp", os.pathsep.join(map(str, [JAR, tmp])),
                        "dev.apksim.art." + test, *extra], check=True, timeout=90,
                       env=font_env if test in ("FontsTest", "DrawingTest", "MeasuresTest") else None)
    if sys.platform == "darwin" and platform.machine() == "arm64" and (ROOT / "work/runtime/libartelf.dylib").exists():
        # The runs above interpret ARM64 libraries. These run them on the processor, and fail if they do not.
        native = ["HostArmTest", "ArmUnixTest", "InterpreterTest", "GuestFilesTest", "SplitPackageTest", "DescriptorStatusTest", "NativeActivityTest", "NativeInputTest"]
        for test in native + (["ComposeTest"] if "ComposeTest" in tests else []):
            extra = [COMPOSE] if test in ("GuestFilesTest", "ComposeTest") and COMPOSE.exists() else []
            subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true", "-Dapksim.art.test.native=true",
                            "-cp", os.pathsep.join(map(str, [JAR, tmp])), "dev.apksim.art." + test, *extra], check=True, timeout=90)
    for hot in 0, 1:  # Only the interpreter, then only translated code. The runs above mix them.
        for test in "ArmCpuTest", "ArmLoopTest", "ArmCallsTest", "ArmJniTest":
            subprocess.run([java, "@art/jvm.options", "@art/jvm-native.options", "@art/jvm-c2.options", "-Djava.awt.headless=true",
                            f"-Dapksim.art.arm64.translateAfter={hot}", "-cp", os.pathsep.join(map(str, [JAR, tmp])),
                            "dev.apksim.art." + test], check=True, timeout=90)
    # The same answers with every method compiled at its first return, and with none.
    for test, options in [("VmTest", ["-Dapksim.art.jitSync=true", "-Dapksim.art.jitThreshold=0"]),
                          ("ThreadTest", ["-Dapksim.art.jitSync=true", "-Dapksim.art.jitThreshold=0"]),
                          ("FaultsTest", ["-Dapksim.art.jitSync=true", "-Dapksim.art.jitThreshold=0"]),
                          ("VmTest", ["-Dapksim.art.jit=false"]),
                          *([("JavaCoreTest", ["-Dapksim.art.jitSync=true", "-Dapksim.art.jitThreshold=0"])] if "JavaCoreTest" in tests else [])]:
        subprocess.run([java, "@art/jvm.options", *options, "-Djava.awt.headless=true",
                        "-cp", os.pathsep.join(map(str, [JAR, tmp])), "dev.apksim.art." + test], check=True, timeout=90)
    if sqlite and COMPOSE.exists():
        with zipfile.ZipFile(COMPOSE) as apk:
            if "lib/arm64-v8a/libdepjavaparent.so" in apk.namelist():
                subprocess.run([java, "@art/jvm.options", "-Djava.awt.headless=true",
                                "-cp", os.pathsep.join(map(str, [JAR, tmp])), "dev.apksim.art.ComposeTest",
                                COMPOSE, "--translate-arm64"], check=True, timeout=90)
    return sqlite


def launch(command, apk, tmp, *, idle=0, cycles=0, home=False):
    log = tmp / "launch.log"
    token = tmp / "test token"
    secret = "private-control-check"
    token.write_text(secret)
    args = ["--no-network", "--headless", "--control", "auto", "--timeout", str(max(180, cycles * 6)) if cycles else "60"]
    if not idle:
        args += ["--activity", ".Main", "--control-token-file", token]
    env = dict(os.environ, APKSIM_T0=str(int(time.time() * 1000)), APKSIM_STANDBY="0",
               APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE="")
    if apk == KEYBOARD and "art" in command:
        env["APKSIM_HOME"] = str(tmp / "keyboard-state")
    with log.open("wb") as out:
        p = subprocess.Popen([*command, *args, apk], stdout=out, stderr=subprocess.STDOUT, env=env)
    try:
        deadline = time.monotonic() + 60
        while True:
            lines = log.read_text(errors="replace")
            port = re.search(r"control port (\d+)", lines)
            frame = re.search(r"first-frame\s+(\d+) ms", lines)
            if port and frame:
                break
            check(p.poll() is None and time.monotonic() < deadline, lines)
            time.sleep(0.05)
        endpoint = ("127.0.0.1", int(port[1]))
        if idle:
            time.sleep(idle)
        else:
            with socket.create_connection(endpoint, 10) as client:
                client.sendall(b"GET / HTTP/1.1\r\n")
                check(not client.recv(4096), "control accepted HTTP")
            with socket.create_connection(endpoint, 10) as client:
                client.sendall(b"quit\n")
                check(b"error" in client.recv(4096), "unauthenticated quit")
        with socket.create_connection(endpoint, 10) as client, client.makefile("rw", encoding="utf-8") as f:
            def send(line, expect):
                f.write(line + "\n")
                f.flush()
                reply = f.readline().strip()
                check(expect in reply, (line, expect, reply))
                return reply

            def shows(expect):
                """The app's own frames bring the new screen, so ask until it is there."""
                end = time.monotonic() + 10
                while expect not in (reply := send("nodes", "")):
                    check(time.monotonic() < end, (expect, reply))
                    time.sleep(0.02)

            def press(label):
                """A button may still be on its way in."""
                end = time.monotonic() + 10
                while "not found" in (reply := send("checked tap-text " + label, "")) and time.monotonic() < end:
                    time.sleep(0.02)
                check("ok tapped" in reply, (label, reply))

            if not idle:
                send("auth " + secret, "ok")
                send("checked ping", "ok pong")
                lease = send("claim", "ok ").split()[1]
                send("touch down 10 10", "ok")
                with socket.create_connection(endpoint, 10) as tab, tab.makefile("rw", encoding="utf-8") as other:
                    def ask(line, expected):
                        other.write(line + "\n")
                        other.flush()
                        reply = other.readline().strip()
                        check(reply == expected, (line, expected, reply))

                    ask("auth " + secret, "ok")
                    ask("claim source", "busy")
                    ask("checked claim human", "ok ok")
                    ask("claim source", "owned")
                    send("checked tap 10 10", "failed error: write lease")
                    send("claim --force", "error: write lease")
                    send("ping", "pong")
                    ask("touch down 10 10", "ok")  # the old gesture was cancelled
                end = time.monotonic() + 5
                while send("claim status", "") != "free":
                    check(time.monotonic() < end, "disconnected tab still holds input")
                    time.sleep(0.02)
                send("claim use " + lease, "error:")
                send("tap 10 10", "error: lease lost")
                send("claim", "ok ")
                send("touch down 10 10", "ok")
                send("touch cancel 10 10", "ok")
                send("claim release", "ok")
                check(lease not in log.read_text(errors="replace"), "control log contains lease ID")
                if "--network-profile" in command:
                    send("network online", "error: --no-network")
                send("checked unsupported", "failed ")
                send("nodes", "ime: not checked")
                if "art" in command:
                    send("checked settle 500 5 0", "ok settled")
                    if apk == KEYBOARD:
                        send("rec checkpoint now", "checkpoint #")
                        latest = send("rec checkpoint now", "checkpoint #").split()[1]
                        send("rec save 0", "from checkpoint " + latest + ")")
                    send("checked settle 1 1000", "failed error: not settled")
                    send("checked settle bad", "failed error: usage:")
                    send("config", "mBounds=Rect(0, 0 - 822, 1782)")
                    send("maxfps", "maxfps 120")
                    send("maxfps 30", "maxfps 30")
                    send("display", "refreshHz=120")
                    send("maxfps 120", "maxfps 120")
                    send("frames", "frames=")
                    send("fps", "fps=")
                    send("type64 /w==", "error:")
                    send("type64 dHdvIHdvcmRz", "ok")
                else:
                    send("type two words", "ok")
                send("nodes", "two words")
                if "art" in command:
                    drawn = send("redraw", "ok drawn=")
                    check(send("redraw", "ok drawn=") == drawn, "an unchanged screen drew other pixels")
                    # The title bar of an edge-to-edge window covers the field, as on a phone, so press a button instead.
                    send("touch down 400 200", "ok")
                    time.sleep(0.4)
                    check(send("redraw", "ok drawn=") != drawn, "a pressed button did not change the drawn pixels")
                    send("touch cancel 400 200", "ok")
                send("keyboard soft on", "software keyboard on")
                send("keyboard show", "showing")
                send("tap-text Check keyboard", "tapped")
                send("nodes", "ime: visible=true")
                send("tap-text Hide keyboard", "tapped")
                time.sleep(0.8)
                send("nodes", "ime: visible=false")
            stats = send("stats", "footprintMb=")
            if idle and apk == COMPOSE:
                send("nodes", "FAB clicks: 0" if home else "Stack 1: 0 taps")
            fields = dict(re.findall(r"(\w+)=(-?\d+)", stats))
            for key in ("frames", "footprintMb", "pid"):
                check(int(fields[key]) > 0, stats)
            for key in ("heapUsedMb", "cpuMs"):
                check(int(fields[key]) >= 0, stats)
            if "art" in command:
                check("engine=art" in stats and int(fields["instructions"]) > 0, stats)
            if cycles:
                print("before navigation", stats, flush=True)
                for n in range(1, cycles + 1):
                    if home:
                        press("Add")
                        press("Save Item 1")
                        shows("Saved 1")
                        press("Saved")
                        shows("Saved 0")
                        press("Trips")
                        before, after = ("Italian", "Roman") if n % 2 else ("Roman", "Italian")
                        shows(f"Packing for {before} vacation")
                        press("Rename")
                        shows(f"Packing for {after} vacation")
                        press("Home")
                        shows("FAB clicks")
                        press("More options")
                        press("About")
                        shows("About ComposeApp")
                        press("Close")
                        shows(f'FAB clicks: {n}"')
                        if n == max(1, min(25, cycles // 2)):
                            # The app's own Compose code is loaded and compiled by now, and stays. More from here on is a leak.
                            time.sleep(32)
                            warm = send("stats", "engine=art")
                            print("idle after", n, "home cycles", warm, flush=True)
                            fields = dict(re.findall(r"(\w+)=(-?\d+)", warm))
                        if n % 25 == 0:
                            print("after", n, "home cycles", send("stats", "engine=art"), flush=True)
                        continue
                    shows(f"Stack 1: {n - 1} taps")
                    press("Tap 1")
                    send("checked recreate", "ok ")
                    press("Deeper")
                    shows("Stack 2")
                    send("checked back", "ok ")
                    shows(f"Stack 1: {n} taps")
                print("after", cycles, "cycles", send("stats", "engine=art"), flush=True)
                time.sleep(32)  # Include the interpreter's idle trim cooldown.
                end = send("stats", "engine=art")
                print("idle after navigation", end, flush=True)
                cooled = dict(re.findall(r"(\w+)=(-?\d+)", end))
                check(int(cooled["frames"]) > int(fields["frames"]), "no navigation frames")
                check(0 < int(cooled["footprintMb"]) <= int(fields["footprintMb"]) + 32,
                      "idle footprint grew by more than the 32 MiB trim threshold")
            send("quit", "ok" if "art" in command else "")
        check(p.wait(15) == 0, log.read_text(errors="replace"))
        return int(frame[1]), int(fields["footprintMb"]), int(fields["heapUsedMb"])
    finally:
        art_jdk.stop_launcher(p)


def facts(cmd):
    """The manifest fixtures say what they see of their own components. testapks/manifest-fixture/expected.txt is what a device gives."""
    folder = ROOT / "testapks/manifest-fixture"
    expected = [line for line in (folder / "expected.txt").read_text().splitlines() if line and not line.startswith("#")]
    open_question = re.compile(r"backInvoked\.(LowLauncher|OtherActivity)=")  # scripts/manifest-fixture-check.sh says why
    for name in "manifest-fixture", "manifest-fixture-process", "manifest-fixture-default-back":
        process = "dev.apksim.manifestfixture" + (":app" if name.endswith("process") else "")
        want = [line.replace("{process}", process) for line in expected]
        if name.endswith("back"):
            want = [line.replace("backInvoked.application=false", "backInvoked.application=true") for line in want if not open_question.match(line)]
        result = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", "40", folder / (name + ".apk")],
                                capture_output=True, timeout=60)
        text = result.stderr.decode("utf-8", "replace") + result.stdout.decode("utf-8", "replace")
        got = re.findall(r"^I/manifestfixture: (.*?)\r?$", text, re.M)
        if name.endswith("back"):
            got = [line for line in got if not open_question.match(line)]
        check(result.returncode == 0 and sorted(got) == sorted(want), (name, sorted(set(got) ^ set(want)), text[-2000:]))
        print(name, len(got), "facts as a device gives them")
    # A television's launcher starts the LEANBACK_LAUNCHER activity, a phone's the LAUNCHER one, and each says so in the intent.
    for name, device, category in (("manifest-fixture", "phone", "LAUNCHER"), ("manifest-fixture-phone-tv", "phone", "LAUNCHER"),
                                   ("manifest-fixture-phone-tv", "tv", "LEANBACK_LAUNCHER"), ("manifest-fixture-tv", "tv", "LEANBACK_LAUNCHER")):
        result = subprocess.run([*cmd, "--headless", "--no-network", "--device", device, "--timeout", "40", folder / (name + ".apk")],
                                capture_output=True, timeout=60)
        text = result.stderr.decode("utf-8", "replace") + result.stdout.decode("utf-8", "replace")
        check(result.returncode == 0 and re.search(r"I/manifestfixture.start: .android.intent.category." + category + r"\W", text)
              and "Alias=alias" in text, (name, device, text[-2000:]))
        print(name, "on a", device, "starts as", category)


def legacy_camera(cmd):
    apk = ROOT / "testapks/legacy-camera-fixture/legacy-camera-fixture.apk"
    result = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", "40", "--permissions", "grant",
                             "--camera", "fake", "--camera-sizes", "160x120,64x48", apk],
                            capture_output=True, timeout=60)
    check(result.returncode == 0 and b"I/legacycamera: preview and JPEG passed" in result.stderr,
          result.stderr[-2000:])
    print("Legacy camera preview callbacks, texture and JPEG capture passed")


def platform_facts(cmd):
    """Platform classes as an app uses them. testapks/platform-fixture/expected.txt is what a device gives."""
    folder = ROOT / "testapks/platform-fixture"
    want = [line for line in (folder / "expected.txt").read_text(encoding="utf-8").splitlines() if line and not line.startswith("#")]
    result = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", "40", folder / "platform-fixture.apk"], capture_output=True, timeout=60)
    text = result.stderr.decode("utf-8", "replace") + result.stdout.decode("utf-8", "replace")
    got = re.findall(r"^I/platformfixture: (.*?)\r?$", text, re.M)
    check(result.returncode == 0 and sorted(got) == sorted(want), ("platform-fixture", sorted(set(got) ^ set(want)), text[-2000:]))
    print("platform-fixture", len(got), "facts as a device gives them")
    # Platform fragments, loaders and dialogs, then platform preferences: the logs of the same activities on the default engine.
    # Draws is written from Android's documentation: the default engine has no ImageWriter and paints a whole surface for a part of it.
    for activity, log, what in ("Parts", "parts.txt", "fragment calls in a device's order"), ("Prefs", "prefs.txt", "steps through a settings screen as a device takes them"), \
            ("Draws", "draws.txt", "steps of drawing on surfaces and image readers"), ("Scrolls", "scrolls.txt", "positions of scrolled text and padding as a device has them"):
        want = (folder / log).read_text(encoding="utf-8").splitlines()
        result = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", "40", "--activity", "dev.apksim.platformfixture." + activity, folder / "platform-fixture.apk"],
                                capture_output=True, timeout=60)
        text = result.stderr.decode("utf-8", "replace")
        got = re.findall(r"^I/parts: (.*?)\r?$", text, re.M)
        check(result.returncode == 0 and got == want, (activity, next((pair for pair in zip(got, want) if pair[0] != pair[1]), (len(got), len(want))), text[-2000:]))
        print("platform-fixture", len(got), what)
    legacy_camera(cmd)
    platform_http(cmd, folder / "platform-fixture.apk")
    credentials(cmd)
    device_probe(cmd)
    app_facts(cmd)
    subprocess.run([sys.executable, ROOT / "scripts/art-cycle-check.py", *cmd], check=True, timeout=150)


def credentials(cmd):
    """Credential Manager without a provider, for the framework's class and androidx's, against an emulator's answers."""
    # This fixture stays alive after logging its answers. Own the JVM so stopping it
    # cannot leave a child of powershell.exe running until the 60-second timeout.
    if "-File" in cmd:
        cmd = [*art_jdk.windows_launcher(), "--engine", "art"]
    known = runpy.run_path(str(ROOT / "scripts/credentials-check.py"))
    for flavour in ("plain", "play"):
        apk = ROOT / f"testapks/credentials-fixture/credentials-fixture-{flavour}.apk"
        app = subprocess.Popen([*cmd, "--headless", "--no-network", "--timeout", "60", apk], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        log = []
        try:
            for line in app.stderr:
                log.append(line.decode("utf-8", "replace").rstrip())
                if log[-1].endswith("credfixture: done"): break
        finally:
            app.kill()
            app.wait(10)
        got = known["answers"]("\n".join(log)) or {}
        wrong = {case: got.get(case) for case, want in known["EXPECTED"].items() if got.get(case) != want}
        check(got and not wrong, ("credentials-fixture", flavour, wrong, log[-20:]))
    print("credentials-fixture", 2 * len(known["EXPECTED"]), "Credential Manager answers as an emulator gives them")


def app_facts(cmd):
    """The fixtures that log what a device tells an app about its manifest and in which order results arrive."""
    manifest, seen = ROOT / "testapks/manifest-fixture", 0

    def logged(apk, tag, *options, limit=60):
        app = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", str(limit), *options, apk], capture_output=True, timeout=limit + 20)
        check(app.returncode == 0, (apk.name, app.returncode, app.stderr[-1500:]))
        return re.findall(rf"^I/{tag}: (.*?)\r?$", app.stderr.decode("utf-8", "replace"), re.M)

    facts = [line for line in (manifest / "expected.txt").read_text(encoding="utf-8").splitlines() if not line.startswith("#")]
    for name, process in ("manifest-fixture", ""), ("manifest-fixture-process", ":app"), ("manifest-fixture-default-back", ""):
        want = {line.replace("{process}", "dev.apksim.manifestfixture" + process) for line in facts}
        if name.endswith("default-back"): want = {line.replace("backInvoked.application=false", "backInvoked.application=true") for line in want}
        got = set(logged(manifest / f"{name}.apk", "manifestfixture"))
        check(got == want, (name, sorted(want ^ got)))
        seen += len(got)
    print("manifest-fixture", seen, "facts of the manifest as a device gives them")
    # A dialog that a stopped activity shows never takes the focus from the one in front.
    results = runpy.run_path(str(ROOT / "scripts/check-activity-results.py"))
    want = results["calls"](("cover focus true", "cover check true", "cover focus false"))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck")
    check(got == want, ("result-fixture", got, want))
    print("result-fixture", len(got), "results, resumes and focus changes in a device's order")
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.EndsAlias")
    check(got == results["ENDS"], ("result-fixture's ways to end several activities", got, results["ENDS"]))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.Client$Tasks", limit=180)  # 20 s here
    check(got == results["TASKS"], ("result-fixture's tasks", got, results["TASKS"]))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.Client$Ups")
    check(got == results["UPS"], ("result-fixture's ways up", got, results["UPS"]))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.Client$Ways", limit=180)  # 20 s here
    check(got == results["WAYS"], ("result-fixture's table of ways up", got, results["WAYS"]))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.Client$Turned")
    check(got == results["TURNED"], ("result-fixture's calls of an activity that was made again", got, results["TURNED"]))
    got = logged(ROOT / "testapks/result-fixture/result-fixture.apk", "ResultCheck", "--activity", "dev.apksim.resultfixture.Client$Sent")
    check(got == results["SENT"], ("result-fixture's results of a PendingIntent", got, results["SENT"]))


def device_probe(cmd):
    """What an API 37 device answers to every query without arguments that the probe app knows (docs/conformance.md)."""
    apk = ROOT / "testapks/composeapp/probe/build/outputs/apk/debug/probe-debug.apk"
    if not apk.exists():
        print("device-probe SKIPPED: build it with (cd testapks/composeapp && ./gradlew :probe:assembleDebug)")
        return
    probe = runpy.run_path(str(ROOT / "scripts/device-probe-check.py"))
    dp = probe["dp"]
    # Probe the simulated Wi-Fi profile with host traffic disabled.
    # Match the permission state used to record app and activity on the reference device.
    # The reference differences describe the stock codec list. Exercise optional codecs separately in test_jar.
    env = os.environ.copy()
    env.pop("APKSIM_ART_FFMPEG", None)
    app = subprocess.run([*cmd, "--headless", "--no-network", "--fresh", "--permissions", "grant", "--timeout", "110", apk],
                         capture_output=True, timeout=130, env=env)
    got = dp.parse(app.stdout.decode("utf-8", "replace"))
    check(b"probe.done=" in app.stdout, ("device-probe did not end", app.returncode, app.stdout[-500:], app.stderr[-1500:]))
    want = {key: value for key, value in dp.read_table(dp.TABLE).items() if key[1] != "test"}
    host = "mac" if platform.system() == "Darwin" and platform.machine().lower() in ("arm64", "aarch64") else "linux"
    known = probe["read_known"](dp.TESTAPP / "device-probe-art-known.tsv", host)[0]
    differs = probe["differences"](want, got)
    new = {key: value for key, value in differs.items() if known.get(key, ("",))[0] != value[1]}
    stale = [key for key in known if key not in differs and not probe["follows"](got, *key)]
    check(not new, ("device-probe differs from the device", new))
    check(not stale, ("device-probe-art-known.tsv lists what no longer differs", stale))
    # A missing parent suppresses comparisons of its children. They are not matches either.
    matches = sum(got.get(key) == value for key, value in want.items())
    print("device-probe", matches, "of", len(want), "exact matches,", len(differs), "known differences,",
          len(want.keys() - got.keys()), "missing,", len(got.keys() - want.keys()), "extra")


def platform_http(cmd, apk):
    """android.net.http against a server here."""
    class Pages(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def answer(self, code, body=b"", **headers):
            self.send_response(code)
            for name, value in headers.items(): self.send_header(name.replace("_", "-"), value)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def do_GET(self):
            if self.path == "/page": self.answer(200, b"hello " * 30 + self.headers["User-Agent"].encode(), X_Answer="yes")
            elif self.path == "/packed": self.answer(200, gzip.compress(b"small"), Content_Encoding="gzip")
            elif self.path == "/moved": self.answer(302, Location="/page")
            elif self.path == "/slow":
                time.sleep(2)
                try: self.answer(200, b"late")
                except OSError: pass
            else: self.answer(404, b"nothing here")
        def do_POST(self):
            body = self.rfile.read(int(self.headers["Content-Length"]))
            if self.path == "/again": self.answer(307, Location="/echo")
            else: self.answer(201, self.headers["Content-Type"].encode() + b": " + body)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pages)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        result = subprocess.run([*cmd, "--headless", "--timeout", "40", "--activity", "dev.apksim.platformfixture.Web",
                                 "--ez", f"http://127.0.0.1:{server.server_port}", "true", apk], capture_output=True, timeout=60)
    finally:
        server.shutdown()
    text = result.stderr.decode("utf-8", "replace")
    got = re.findall(r"^I/parts: (.*?)\r?$", text, re.M)
    page = "hello " * 30 + "fixture/1"
    want = [f"page 200 {page} done 1 [yes] true", "packed 200 small done 1 null true", f"moved redirect 302 200 {page} done 2 [yes] true",
            "sent 201 text/plain: a body of some bytes done 1 null true", "sent on redirect 307 201 text/plain: kept over a redirect done 2 null true",
            "missing 404 nothing here done 1 null true", "canceled canceled true", f"connection {page}", "down"]
    check(result.returncode == 0 and got == want, ("Web", got, text[-2000:]))
    print("platform-fixture", len(got), "requests of the platform's HTTP client")


def surface_facts(cmd):
    """A GLSurfaceView through a pause, a resume and its removal, and an app's own EGL code. The first list is what the default
    engine gives (scripts/replaced-class-check.sh)."""
    apk = ROOT / "testapks/replaced-class-fixture/replaced-class-fixture.apk"
    turn = ["onSurfaceCreated on a GL thread", "its GL10 has GLES20's version true", "onSurfaceChanged to the view's size true",
            "60 frames paced by the display true", "shows what a real GL drew true"]
    # At 10 fps only watched window surfaces should wait for the display.
    for activity, want in (("GlActivity", ["GLSurfaceView made", *turn, "paused", *turn, "removed"]),
                           ("EglActivity", ["config draws into windows true, with ES 2 true, has an id true, its sizes add up true",
                                            "room for no config: true, 0", "ten frames for nobody take most of a second false",
                                            "ten frames for a view's Surface take most of a second true",
                                            "ten frames for its SurfaceHolder take most of a second true"])):
        cap = ["--max-fps", "10"] if activity == "EglActivity" else []
        result = subprocess.run([*cmd, "--headless", "--no-network", *cap, "--timeout", "60", "--activity", "dev.apksim.replacedfixture/." + activity, apk],
                                capture_output=True, timeout=80)
        text = result.stderr.decode("utf-8", "replace")
        got = re.findall(r"^I/replacedfixture: (.*?)\r?$", text, re.M)
        check(result.returncode == 0 and got == want, (activity, got, text[-2000:]))
        print("replaced-class-fixture", activity, len(got), "facts about EGL")
    # Without OpenGL the same code gets no display, as on a device that has none. The other option has nothing to change here.
    result = subprocess.run([*cmd, "--headless", "--no-network", "--gles", "off", "--move-shared-data", "--timeout", "60",
                             "--activity", "dev.apksim.replacedfixture/.EglActivity", apk], capture_output=True, timeout=80)
    text = result.stderr.decode("utf-8", "replace")
    check(result.returncode == 0 and "I/replacedfixture: room for no config: false, -1" in text.splitlines(), ("--gles off", text[-2000:]))
    print("replaced-class-fixture EglActivity gets no display with --gles off")


def view_facts(cmd):
    """Layouts, drawables, text, animations, input and windows. testapks/view-fixture/expected.txt is what the default
    engine gives, except where a comment there says what a phone does instead."""
    folder = ROOT / "testapks/view-fixture"
    want = [line for line in (folder / "expected.txt").read_text(encoding="utf-8").splitlines() if line and not line.startswith("#")]
    result = subprocess.run([*cmd, "--headless", "--no-network", "--timeout", "90", folder / "view-fixture.apk"], capture_output=True, timeout=110)
    text = result.stderr.decode("utf-8", "replace") + result.stdout.decode("utf-8", "replace")
    got = re.findall(r"^I/viewfixture: (.*?)\r?$", text, re.M)
    check(result.returncode == 0 and sorted(got) == sorted(want), ("view-fixture", sorted(set(got) ^ set(want)), text[-2000:]))
    print("view-fixture", len(got), "facts about views")


def view_drag(cmd):
    """Drags between views, a change of the night mode told to views, and the ends of a text selection moved by hand."""
    log = tempfile.TemporaryFile()
    p = subprocess.Popen([*cmd, "--headless", "--no-network", "--control", "auto", "--timeout", "60", "--activity", ".PickerFacts",
                          ROOT / "testapks/view-fixture/view-fixture.apk"], stdout=log, stderr=subprocess.STDOUT)
    def text():
        log.seek(0)
        return log.read().decode("utf-8", "replace")
    try:
        end = time.monotonic() + 40
        while not (port := re.search(r"control port (\d+)", text())) or "first-frame" not in text():
            check(p.poll() is None and time.monotonic() < end, text()[-2000:])
            time.sleep(.05)
        with socket.create_connection(("127.0.0.1", int(port[1])), 20) as client, client.makefile("rw", encoding="utf-8") as f:
            def send(line):
                f.write(line + "\n")
                f.flush()
                return f.readline().strip()
            def until(want):
                stop = time.monotonic() + 10
                while want not in (seen := send("nodes")):
                    check(time.monotonic() < stop, (want, seen))
                    time.sleep(.05)
            send("open viewfixture://drag")
            until("Drag me")
            for target, want in ((380, " 1mine 5mine 3hello@200,100mine 4truemine"), (580, " 4truemine 1mine 5mine 6mine 4truemine")):
                send("touch down 100 200")
                until("1mine" if target == 380 else "4truemine 1mine")
                send("touch move 200 300")
                send(f"touch move 200 {target}")
                check(send(f"touch up 200 {target}") == "ok", "lift")
                until(want)
            until("hello")  # the field took the second drop
            send("open viewfixture://slow")  # a view that takes 90 ms for some moves still learns the finger's own pace
            until("falls behind")
            send("drag 100 300 100 1300")
            until("kept pace")
            send("open viewfixture://keys")
            until("keys:")
            for keys in "K ctrl", "J ctrl", "A", "A ctrl", "B ctrl", "B ctrl shift", "K 2 ctrl":
                check(send("key " + keys) == "ok", keys)
            until("keys: view activity First Second view view")
            check(send("insets").endswith("DecorView Insets{left=0, top=48, right=0, bottom=48} ime=Insets{left=0, top=0, right=0, bottom=0}"), send("insets"))
            send("open viewfixture://dark")  # the activity takes the change itself, so its views hear of it
            until("waiting")
            send("tap-text waiting")
            until("waiting told32")
            send("open viewfixture://select")  # a long press picks a word, and the drops at its ends pick more or fewer
            until("quick brown fox")
            send("touch down 330 440")
            until("Copy")
            send("touch up 330 440")
            check("selected 16-19" in send("nodes") and "Paste" not in send("nodes"), "word")
            for start, stops, want in ((375, (400, 440, 480), "selected 16-25"), (275, (260, 230, 180), "selected 10-25")):
                send(f"touch down {start} 492")
                for x in stops:
                    send(f"touch move {x} 492")
                send(f"touch up {stops[-1]} 492")
                until(want)
            send("tap-text Copy")
            until("selected 25-25")
            send("tap 100 440")
            until("Paste")  # offered by itself right after a copy
            send("tap-text Paste")
            until("The brown fox jumpsquick")
            send("quit")
        check(p.wait(15) == 0, text()[-2000:])
        print("view-fixture drags text to a view and into a field")
    finally:
        art_jdk.stop_launcher(p)
        log.close()


def split_apks(cmd, tmp):
    """The same app in bundletool, APKPure, APKMirror and unpacked layouts, without an SDK."""
    bundle = ROOT / "testapks/split-fixture/split-fixture.apks"
    with zipfile.ZipFile(bundle) as z:
        parts = {Path(n).stem: z.read(n) for n in z.namelist() if n.endswith(".apk")}
    folder = tmp / "split folder"
    folder.mkdir()
    xapk, apkm = tmp / "sample.xapk", tmp / "sample.apkm"
    package = "dev.apksim.splitfixture"
    with zipfile.ZipFile(xapk, "w") as x, zipfile.ZipFile(apkm, "w") as m:
        x.writestr("manifest.json", json.dumps({"package_name": package}))
        m.writestr("info.json", json.dumps({"pname": package}))
        for i, (stem, data) in enumerate(parts.items()):
            # Neither order nor file names identify the base in the folder.
            (folder / f"{i}.apk").write_bytes(data)
            if stem == "base-master":
                x.writestr(package + ".apk", data)
                m.writestr("base.apk", data)
            else:
                name = "feature" if stem == "feature-master" else "config." + stem[5:]
                x.writestr(name + ".apk", data)
                m.writestr("split_" + name + ".apk", data)

    def run(target):
        # Automatic native detection must look inside the ABI split too.
        flags = [] if target == bundle else ["--translate-arm64"]
        # The Mac sandbox blocks loopback too. Only the download cases need the local HTTP server.
        if isinstance(target, Path):
            flags.append("--no-network")
        return subprocess.run([*cmd, "--headless", *flags, "--locale", "de-DE",
                               "--exit-after-first-frame", target], capture_output=True, timeout=60)

    # Main also checks splitSourceDirs and lists and opens assets across the base and feature.
    expected = (b"splitfixture: ok greeting=Hallo density=xhdpi native=42 feature=feature-ok "
                b"splits=config.arm64_v8a,config.de,config.xhdpi,feature")
    for target in (bundle, xapk, apkm, folder):
        result = run(target)
        check(result.returncode == 0 and expected in result.stderr and b"first-frame" in result.stderr,
              (target, result.returncode, result.stderr[-2000:]))
    class Download(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = downloads[self.path.split("?")[0]]
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    downloads = {"/" + f.name: f.read_bytes() for f in (bundle, apkm, xapk)}
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Download) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            for path in downloads:
                result = run(f"http://127.0.0.1:{server.server_port}{path}?file=ignored.apk")
                check(result.returncode == 0 and expected in result.stderr and b"first-frame" in result.stderr,
                      (path, result.returncode, result.stderr[-2000:]))
        finally:
            server.shutdown()

    for stem, error in (("base-master", b"more than one base APK"), ("feature-master", b"two splits named feature")):
        (folder / "extra.apk").write_bytes(parts[stem])
        result = run(folder)
        check(result.returncode == 2 and error in result.stderr,
              ("duplicate " + stem, result.returncode, result.stderr[-1500:]))
    print("split-fixture passed for .apks, .xapk, .apkm and a folder of APKs")


def bad_inputs(cmd, tmp):
    for flags in (["--no-native", "--allow-native"], ["--no-native", "--translate-arm64"], ["--ez", "flag", "yes"],
                  ["--ez", "flag"], ["--instrument", FOCUS], ["--activity", "Missing"], ["--device", "unsupported"],
                  ["--control-token-file", tmp / "test token"], ["--timeout", "0"], ["--max-fps", "0"], ["--max-fps", "121"], ["--gles", "maybe"], ["-e", "class", "Missing"],
                  ["--bluetooth", "maybe"], ["--biometrics", "maybe"], ["--ble", "invalid-peripheral"], ["--health", "unknown"],
                  ["--network", "bogus", tmp / "unsupported.har"],
                  ["--network", "replay", tmp / "missing.har"], ["--network-profile", "bandwidth:-1"], ["--permissions", "all"], ["--adb", "65536"], ["--adb", "auto", "--control", "auto", "--control-token-file", tmp / "test token"]):
        result = subprocess.run([*cmd, "--headless", *flags, FOCUS], capture_output=True, timeout=30)
        check(result.returncode == 2, (flags, result.stderr))
    with zipfile.ZipFile(FOCUS) as z:
        manifest, original = z.read("AndroidManifest.xml"), z.read("classes.dex")
    for offset, value in [(4, b"099\0"), (56, struct.pack("<I", 0x7fffffff))]:
        dex = bytearray(original)
        dex[offset:offset + 4] = value
        apk = tmp / "broken input.apk"
        with zipfile.ZipFile(apk, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("AndroidManifest.xml", manifest)
            z.writestr("classes.dex", dex)
        result = subprocess.run([*cmd, "--headless", "--exit-after-first-frame", apk], capture_output=True, timeout=30)
        check(result.returncode == 2 and b"bad DEX header" in result.stderr, result.stderr)
    result = subprocess.run([*cmd, "--headless", "--timeout", "1", FOCUS], capture_output=True, timeout=30)
    check(result.returncode == 124, result.stderr)


def compare(tmp, runs, sqlite, min_saving):
    # Same metric and tolerance as the idle check. There is no standby and no meaningful warm mode.
    config = json.loads((ROOT / "scripts/footprint-gate.json").read_text())
    gate = runpy.run_path(str(ROOT / "scripts/startup-gate.py"))
    metric = "idle footprint"
    budget = config["metrics"][metric]
    cases = [(FOCUS, None), (KEYBOARD, None)]
    if COMPOSE.exists():
        cases.append((COMPOSE, "SecondActivity"))
        if sqlite:
            cases.append((COMPOSE, "MainActivity"))
    for apk, activity in cases:
        label = activity or apk.name
        options = ["--activity", activity] if activity else []
        commands = [[str(ROOT / "apksim"), *options, "--engine", engine] for engine in ("apksim", "art")]
        for cmd in commands:
            subprocess.run([*cmd, "--headless", "--no-network", "--exit-after-first-frame", apk],
                           check=True, timeout=60, env=dict(os.environ, APKSIM_STANDBY="0",
                                                          APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE=""))
        samples = {"apksim": [], "art": []}
        for i in range(runs):
            for cmd in commands[::1 if i % 2 == 0 else -1]:
                sample = launch(cmd, apk, tmp, idle=gate["MEMORY_HOLD"], home=activity == "MainActivity")
                samples[cmd[-1]].append(sample)
                print(label, cmd[-1], "first-frame ms, idle footprint MiB, heap MiB", sample, flush=True)
        medians = {e: list(map(statistics.median, zip(*s))) for e, s in samples.items()}
        print(label, "medians", medians, flush=True)
        pairs = {side: {"memory": {metric: [sample[1] for sample in samples[engine]]}}
                 for side, engine in (("base", "apksim"), ("head", "art"))}
        row, = gate["judge"]({metric: budget}, pairs, config["alpha"])
        print(label, metric, row, flush=True)
        check(row["head_median"] <= row["limit"], f"{label} exceeds {row['limit']:.1f} MiB")
        if min_saving is not None:
            check(row["head_median"] <= row["base_median"] * (1 - min_saving / 100),
                  f"{label} saved less than {min_saving}% idle memory")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--windows", metavar="SHELL", default="powershell" if os.name == "nt" else None)
    parser.add_argument("--compare", type=int, metavar="PAIRS")
    parser.add_argument("--cycles", type=int, help="repeat recreation, navigation and Back on the Compose sample's SecondActivity")
    parser.add_argument("--compose-cycles", type=int, help="repeat Home, saved places, Trips, SQLite writes and dialogs")
    parser.add_argument("--min-saving", type=float, help="also require this percent idle footprint reduction for each pair of medians")
    args = parser.parse_args()
    if args.min_saving is not None and (not args.compare or not 0 <= args.min_saving < 100):
        parser.error("--min-saving needs --compare and a percentage in [0, 100)")
    os.chdir(ROOT)
    launcher = ([args.windows, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(ROOT / "apksim.ps1")]
                if args.windows else [str(ROOT / "apksim")])
    with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="art checks ") as temp:
        tmp = Path(temp)
        native_drivers(tmp)
        sqlite = test_jar(tmp)
        cmd = [*launcher, "--engine", "art"]
        check_plugins(tmp, [cmd], os.pathsep.join(map(str, [JAR, tmp])))
        check_guest_plugins(tmp, [cmd])
        check_wear_manager(tmp, [cmd])
        check_framework_calls(tmp, [cmd])
        arm = ROOT / "testapks/arm64-fixture/arm64-fixture.apk"
        automatic = platform.system() == "Darwin" or (
            platform.system() in ("Linux", "Windows") and platform.machine().lower() in ("amd64", "x86_64"))
        flags = [] if automatic else ["--translate-arm64"]
        result = subprocess.run([*cmd, "--headless", "--allow-native", *flags, "--exit-after-first-frame", arm],
                                capture_output=True, timeout=60)
        on_cpu = platform.system() == "Darwin" and platform.machine() == "arm64" and (ROOT / "work/runtime/libartelf.dylib").exists()
        way = b"running ARM64 Android libraries natively" if on_cpu else b"interpreting ARM64"
        check(result.returncode == 0 and way in result.stderr and b"first-frame" in result.stderr, result.stderr)
        result = subprocess.run([*cmd, "--headless", "--allow-native", "--translate-arm64", "--no-network",
                                 "--exit-after-first-frame", arm], capture_output=True, timeout=60)
        check(result.returncode == 0 and b"interpreting ARM64" in result.stderr and b"first-frame" in result.stderr,
              result.stderr)
        if sqlite and COMPOSE.exists():
            with zipfile.ZipFile(COMPOSE) as apk:
                if "lib/arm64-v8a/libeglfixture.so" in apk.namelist():
                    from png_pixels import read_png
                    # The software EGL producer uses the upper half. The canvas producer draws a 32x24
                    # buffer into the TextureView in the lower half of the screen.
                    shot = tmp / "native surface.png"
                    result = subprocess.run([*cmd, "--headless", "--allow-native", "--translate-arm64", "--no-network",
                                             "--activity", ".NativeSurfaceActivity", "--exit-after-first-frame", "--shot", shot, COMPOSE],
                                            capture_output=True, timeout=90)
                    check(result.returncode == 0 and b"first-frame" in result.stderr, result.stderr[-1500:])
                    w, h, pixel = read_png(shot)
                    colors = [pixel(x * w // 4, y * h // 8) for y in (5, 7) for x in (1, 3)]
                    check(colors == [(255, 0, 0, 255)] + [(0, 255, 0, 255)] * 3, ("native TextureView", colors))
        shot = tmp / "focus screen.png"
        subprocess.run([*cmd, "--headless", "--network-profile", "offline", "--ez", "one", "TRUE", "--ez", "two", "fAlSe",
                        "--exit-after-first-frame", "--shot", shot, FOCUS], check=True, timeout=60)
        data = shot.read_bytes()
        check(data[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", data[16:24]) == (822, 1782), "phone screenshot")
        # --no-network is also passed by launch. The radio lock must win over an explicit profile.
        print("keyboard first-frame ms, footprint MiB, heap MiB", launch([*cmd, "--network-profile", "online"], KEYBOARD, tmp))
        for tag, greeting in [("pt-BR", "Oi"), ("en-US", "Hello")]:
            result = subprocess.run([*cmd, "--headless", "--locale", tag, LOCALE], capture_output=True, text=True, timeout=30)
            check(result.returncode == 0 and f"default={tag} configuration={tag} greeting={greeting}" in result.stderr
                  and f"system={tag}" in result.stderr, result.stderr)
        # App.onCreate reads connectivity in the process fixture, even with networking disabled.
        process = ROOT / "testapks/process-fixture/process-fixture.apk"
        result = subprocess.run([*cmd, "--headless", "--no-network", "--exit-after-first-frame", process],
                                capture_output=True, timeout=60)
        check(result.returncode == 0 and b"first-frame" in result.stderr, result.stderr)
        if not args.windows and sqlite:  # bash, Unix signals and a shared SQLite database
            subprocess.run([sys.executable, ROOT / "scripts/art-processes-check.py"], check=True, timeout=900)
        if not args.windows:
            subprocess.run([sys.executable, ROOT / "scripts/push-check.py", "--engine", "art"], check=True, timeout=300)
        facts(cmd)
        platform_facts(cmd)
        view_facts(cmd)
        surface_facts(cmd)
        view_drag(cmd)
        split_apks(cmd, tmp)
        bad_inputs(cmd, tmp)
        if args.windows:
            print("focus first-frame ms, idle footprint MiB, heap MiB", launch(cmd, FOCUS, tmp, idle=6))
        if args.cycles is not None:
            check(args.cycles > 0 and COMPOSE.exists(), "--cycles needs the debug Compose sample APK and a positive count")
            launch([*cmd, "--activity", "SecondActivity"], COMPOSE, tmp, idle=6, cycles=args.cycles)
        if args.compose_cycles is not None:
            check(args.compose_cycles > 0 and sqlite and COMPOSE.exists(),
                  "--compose-cycles needs the debug Compose APK, JDK 22+ SQLite adapter and a positive count")
            launch(cmd, COMPOSE, tmp, idle=6, cycles=args.compose_cycles, home=True)
        if args.compare is not None:
            check(not args.windows and args.compare > 0, "--compare needs the local default engine and a positive count")
            compare(tmp, args.compare, sqlite, args.min_saving)
    print("art engine checks passed")


if __name__ == "__main__":
    main()
