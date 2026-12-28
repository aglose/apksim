#!/usr/bin/env python3
"""Compare trusted APKs or run a shared desktop in one JVM (Mac, source checkout)."""
import argparse
from contextlib import ExitStack, contextmanager
import os
from pathlib import Path
import re
import runpy
from statistics import mean, median
import subprocess
from tempfile import TemporaryDirectory
import time
from zipfile import ZipFile

from png_pixels import read_png
from throughput import processes, tree
from shared_jvm import android_sdk, fixture_apk, local_jdk, plugin, pressure, prepare, prepare_apps

ROOT = Path(__file__).resolve().parents[1]
helpers = runpy.run_path(str(ROOT / "scripts/headless-os-check.py"))
ctl, wait_for, stats, private_mb = (helpers[k] for k in ("ctl", "wait_for", "stats", "private_mb"))
FIXTURES = ("keyboard", "focus")
LABELS = ("ime: not checked", "cell12")
SCREENS = ("dev.apksim.keyboardfixture.Main", "dev.apksim.focusfixture.MainActivity")


def fixtures(folder):
    # Same compiled ID and asset path in each APK, with different contents. Retain the original DEX.
    aapt, android = android_sdk()
    for name in FIXTURES:
        source = ROOT / "testapks" / f"{name}-fixture"
        tmp = folder / name
        assets = tmp / "assets"
        assets.mkdir(parents=True)
        layout = tmp / "res/layout"
        layout.mkdir(parents=True)
        (layout / "pair_label.xml").write_text(
            '<TextView xmlns:android="http://schemas.android.com/apk/res/android" '
            'android:layout_width="wrap_content" android:layout_height="wrap_content" '
            'android:text="@string/pair_marker"/>')
        for suffix in ("", "-fr"):
            res = tmp / "res" / ("values" + suffix)
            res.mkdir()
            (res / "pair.xml").write_text(
                f'<resources><string name="pair_marker">{name}{suffix}</string></resources>')
        (assets / "marker.txt").write_text(name)
        apk = folder / f"{name}.apk"
        subprocess.run([aapt, "compile", "--dir", tmp / "res", "-o", tmp / "res.zip"], check=True, timeout=10)
        subprocess.run([aapt, "link", "-o", apk, "-I", android, "--manifest", source / "AndroidManifest.xml",
                        "-A", assets, tmp / "res.zip"], check=True, timeout=10)
        with ZipFile(source / f"{name}-fixture.apk") as original, ZipFile(apk, "a") as out:
            out.writestr("classes.dex", original.read("classes.dex"))


@contextmanager
def launch(folder, index, jar=None, large=None, direct=False, tiled=False, window=False, interactive=False):
    pressure()
    apks = large or [folder / f"{name}.apk" for name in FIXTURES]
    log = folder / f"{index}.log"
    args = [ROOT / "apksim", "--no-defaults", "--headless", "--no-network", "--no-autofill", "--fresh",
            "--locale", "en-US", "--control", "auto", "--peer", apks[1 - index]]
    if tiled:
        args.extend(["--device", "1233x820@1", "--device-kind", "desktop",
                     "--peer", folder / "notes.apk"])
        if window:
            args.remove("--headless")
            args.extend(["--window", "background"])
    if jar:
        args.extend(["--plugin", jar])
    env = dict(os.environ, APKSIM_HOME=str(folder), APKSIM_STANDBY="0", APKSIM_NO_PIN="1",
               APKSIM_NO_TRAIN="1", APKSIM_APK_AOT="0", APKSIM_APK_AOT_AUTO="0",
               _JAVA_OPTIONS=f"-XX:ActiveProcessorCount=2 -Xmx{256 if large else 192}m")
    if direct:
        env["_JAVA_OPTIONS"] += " -Dcheck.direct=true"
    port = None
    with log.open("w") as out:
        proc = subprocess.Popen(args + [apks[index]], cwd=ROOT, env=env, stdout=out, stderr=subprocess.STDOUT)
    try:
        until = time.monotonic() + 20
        while proc.poll() is None and time.monotonic() < until:
            match = re.search(r"\[apksim\] control port (\d+)", log.read_text(errors="replace"))
            if match:
                port = int(match[1])
                break
            time.sleep(.025)
        if not port:
            raise RuntimeError("no control port")
        wait_for(port, ("FAB clicks:", "Stopwatch")[index] if large else LABELS[index])
        assert stats(port)["pid"] == proc.pid
        yield port, proc.pid
        if interactive:
            proc.wait()
    except BaseException:
        print(log.read_text(errors="replace")[-6000:])
        raise
    finally:
        if port and proc.poll() is None:
            try:
                ctl(port, "quit")
            except (OSError, RuntimeError):
                pass
        try:
            proc.wait(timeout=4)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=4)
    if proc.returncode:
        raise RuntimeError(f"app exited with {proc.returncode}")
    output = log.read_text(errors="replace")
    if jar and re.search(r"ClassNotFoundException.*com\.android\.deskclock\.indexing\.IndexingJobService", output):
        raise AssertionError("Clock job reached the primary loader")
    warnings = output.count("Callsite: VRI-cache")
    if warnings:
        raise AssertionError(f"{warnings} unreleased cached surface controls in {apks[index].name}")


def check_screen(folder, port, focused, visible):
    # The grid paints the focused cell yellow. Sample well inside it, clear of the centered label.
    path = folder / "screen.png"
    path.unlink(missing_ok=True)
    ctl(port, f'shot --raw {path.relative_to(ROOT)}')
    w, _, pixel = read_png(path)
    yellow = []
    for row in range(3):
        for col in range(3):
            r, g, b, _ = pixel(w * col // 3 + 20, row * 200 + 100)
            # The focus highlight can darken #ffcc00 to #e0b300.
            if r >= 220 and abs(g - .8 * r) <= 2 and b < 5:
                yellow.append(f"cell{row}{col}")
    assert yellow == ([focused] if visible else []), (focused, visible, yellow)


def run(folder, jar, large=None, direct=True):
    with ExitStack() as stack:
        direct = bool(jar and direct)
        a = stack.enter_context(launch(folder, 0, jar, large, direct))
        if large:
            screens = ("dev.apksim.composeapp.MainActivity", "com.android.deskclock.DeskClock")
            labels = ("FAB clicks: 1", "Stopwatch")
            ctl(a[0], "tap 733 1533")
            wait_for(a[0], labels[0])
        else:
            screens, labels = SCREENS, LABELS
            ctl(a[0], "type retained")
            wait_for(a[0], "retained")
        b = a if jar else stack.enter_context(launch(folder, 1, large=large))
        if not jar and ctl(b[0], "home") != "ok":
            raise RuntimeError("second app did not go Home")
        apps = (a, b)

        trace = stack.enter_context((folder / "0.log").open("rb")) if direct else None

        def switch(target, warm=True):
            port, pid = apps[target]
            automatic = direct and warm
            if automatic:
                trace.seek(0, os.SEEK_END)
                pending = b""
            start = time.monotonic()
            if ctl(apps[1 - target][0], "home") != "ok":
                raise RuntimeError("home failed")
            before = None
            if not automatic:
                before = stats(port)["frames"]
                resumed = ctl(port, "resume")
                if resumed != "ok":
                    raise RuntimeError(f"resume failed: {resumed}")
            while True:
                sample = stats(port)
                assert sample["pid"] == pid
                if before is None:
                    # The plugin samples at Resume, so a frame before Home cannot satisfy the wait.
                    pending += trace.read()
                    match = re.search(rb"\[pair\] resume from (\d+)\n", pending)
                    if match:
                        before = int(match[1])
                if before is not None and sample["frames"] > before:
                    break
                if time.monotonic() - start > 3:
                    raise RuntimeError("no new frame")
                time.sleep(.001)
            nodes = ctl(port, "nodes")
            elapsed = (time.monotonic() - start) * 1000
            assert labels[target] in nodes and labels[1 - target] not in nodes, nodes[:500]
            assert large or target or "retained" in nodes, nodes[:500]
            assert ctl(port, "stack") == screens[target] + "=resumed"
            if not jar:
                assert ctl(apps[1 - target][0], "stack") == screens[1 - target] + "=stopped"
            return elapsed

        switch(1, warm=False)

        def key(name, message):
            log = folder / ("0.log" if jar else "1.log")
            start = log.stat().st_size
            ctl(b[0], "key " + name)
            until = time.monotonic() + 2
            while time.monotonic() < until:
                response = log.read_bytes()[start:].decode(errors="replace")
                match = re.search("focusfixture: " + message + r" (cell[0-2][0-2])", response)
                if match:
                    return match[1]
                time.sleep(.01)
            raise RuntimeError(f"missing {message}")

        if large:
            assert 'text="00"' not in ctl(b[0], "nodes"), "expected a fresh Clock tab"
            ctl(b[0], "tap-text Stopwatch")
            wait_for(b[0], 'text="00"')
            ctl(b[0], "settle")
            labels = (labels[0], 'text="00"')
        else:
            ctl(b[0], "logcat on")
            key("DPAD_RIGHT", "focus")
            focused = key("DPAD_DOWN", "focus")
        switch(0)
        pressure()
        time.sleep(6)
        pressure()
        pids = sorted({a[1], b[1]})
        sizes = [private_mb(pid) for pid in pids]
        assert min(sizes) > 0
        if jar:
            ctl(a[0], "memory moderate")  # write colliding names before the repeated switches
        times = [switch(1 - i % 2) for i in range(12)]
        switch(1)
        if jar:
            ctl(b[0], "memory moderate")
        if not large:
            check_screen(folder, b[0], focused, True)
            clicked = key("DPAD_CENTER", "click")
            assert clicked == focused, (clicked, focused)
        switch(0)
        if jar:
            ctl(a[0], "memory moderate")
            log = (folder / "0.log").read_text(errors="replace")
            if large:
                checks = re.findall(r"\[pair\] independent labels active=([\w.]+)", log)
                assert checks == ["dev.apksim.composeapp", "com.google.android.deskclock", "dev.apksim.composeapp"], checks
            else:
                checks = re.findall(r"\[pair\] independent contexts id=(0x[0-9a-f]+) active=([\w.]+)", log)
                assert [pkg for _, pkg in checks] == ["dev.apksim.keyboardfixture", "dev.apksim.focusfixture",
                                                     "dev.apksim.keyboardfixture"], checks
                assert len({rid for rid, _ in checks}) == 1
                print(f"independent contexts passed on both screens, matching ID {checks[0][0]}", flush=True)
        if large:
            ctl(a[0], "tap 733 1533")
            wait_for(a[0], "FAB clicks: 2")
        else:
            check_screen(folder, a[0], focused, False)
            ctl(a[0], "type again")
            wait_for(a[0], "retainedagain")
        print(f"pids {pids} idle MiB {[round(x, 1) for x in sizes]} total {sum(sizes):.1f}, "
              f"12 switches ms median {median(times):.2f} max {max(times):.2f}", flush=True)
        return sum(sizes), times


@contextmanager
def shell_launch(folder, workspace, primary="dev.apksim.composeapp", labels=("Trip notes", "Stopwatch", "FAB clicks:")):
    pressure()
    env = dict(os.environ, APKSIM_HOME=str(folder), APKSIM_NO_PIN="1", APKSIM_NO_TRAIN="1",
               APKSIM_APK_AOT="0", APKSIM_APK_AOT_AUTO="0", APKSIM_STANDBY="1",
               _JAVA_OPTIONS="-XX:ActiveProcessorCount=2 -Xmx256m")
    args = [ROOT / "apksim", "os", "--window", "background", "--control", "auto", "--theme", "light",
            "--weather", "off", "--shared-jvm", workspace]
    for extra in (["--size", "822x1782"], [workspace / "Workspace.apk"], ["--shared-jvm", workspace]):
        bad = subprocess.run(args + extra, cwd=ROOT, env=env, capture_output=True, timeout=5)
        assert bad.returncode == 2 and b"--shared-jvm" in bad.stderr, bad.stderr
    missing = subprocess.run(args[:-1] + [folder], cwd=ROOT, env=env, capture_output=True, timeout=5)
    assert missing.returncode == 2 and b"Workspace.apk" in missing.stderr, missing.stderr
    if (workspace / "app-count").exists():
        invalid = folder / "invalid desktop"
        invalid.mkdir(exist_ok=True)
        for name in ("desktop.jar", "Workspace.apk"):
            (invalid / name).write_bytes(b"placeholder")
        for count, error in (("7", b"app-count"), ("2x", b"app-count"), ("2", b"guest-1.apk")):
            (invalid / "app-count").write_text(count)
            bad = subprocess.run(args[:-1] + [invalid], cwd=ROOT, env=env, capture_output=True, timeout=5)
            assert bad.returncode == 2 and error in bad.stderr, bad.stderr
    log = folder / "shell.log"
    with log.open("w") as out:
        proc = subprocess.Popen(args, cwd=ROOT, env=env, stdout=out, stderr=subprocess.STDOUT)
    control = pid = app_log = None
    try:
        until = time.monotonic() + 10
        while proc.poll() is None and time.monotonic() < until:
            output = log.read_text(errors="replace")
            m = re.search(r"shell control port (\d+)", output)
            if m:
                control = int(m[1])
                app_log = Path(re.search(r"shell logs in (.+)", output)[1]) / "Workspace.log"
                break
            time.sleep(.025)
        if not control:
            raise RuntimeError("no shell port")
        assert ctl(control, "state") == "mode=home front=- apps=Workspace:stopped:0:0 shade=closed"
        assert ctl(control, "slots") == "Workspace=dock:0"
        # Open the actual dock icon. Device coordinates account for the window's scale.
        assert ctl(control, "tap 165 672") == "ok"
        state = wait_for(control, "mode=app front=Workspace apps=Workspace:running:", cmd="state")
        port = int(state.split("running:")[1].split(":")[0])
        wait_for(port, *labels)
        pid = stats(port)["pid"]
        data = folder / "cache/data" / primary
        assert (data / "sharedjvm-0").is_dir() and not (data / "default").exists()
        wait_for(control, "feed=1 recent=1 visible=1 active=0 frame=1", cmd="presentation 0")
        assert ctl(control, "snapshot 0").startswith("width=1233 height=820 ")
        yield port, pid, control, proc.pid, app_log
    except BaseException:
        print(log.read_text(errors="replace")[-2000:])
        if app_log and app_log.exists():
            print(app_log.read_text(errors="replace")[-3500:])
        raise
    finally:
        if proc.poll() is None:
            try:
                if control:
                    ctl(control, "quit")
                else:
                    proc.terminate()
            except (OSError, RuntimeError):
                proc.terminate()
            try:
                proc.wait(timeout=6)
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait(timeout=5)
        if pid:
            until = time.monotonic() + 4
            while pid in processes() and time.monotonic() < until:
                time.sleep(.05)
            assert pid not in processes(), "app still running after shell quit"
        if app_log and app_log.parent.name == f"apksim-shell-{proc.pid}" and app_log.exists():
            output = app_log.read_text(errors="replace")
            app_log.unlink()
            app_log.parent.rmdir()
    assert proc.returncode == 0, proc.returncode
    for line in output.splitlines():
        if line.startswith("[apksim] gaps:"):
            print(line)
    assert "exit 0: quit command" in output and "Callsite: VRI-cache" not in output
    assert "ClassNotFoundException: com.android.deskclock.indexing.IndexingJobService" not in output


def alias_apk(folder, source):
    # The target has the same fully qualified class name as the primary. Both wrong launchers
    # name missing classes, so ignoring either priority or enabled will fail at launch.
    aapt, android = android_sdk()
    manifest = folder / "AndroidManifest.xml"
    apk = folder / "alias.apk"
    target = SCREENS[1]

    def launcher(priority):
        return (f'<intent-filter android:priority="{priority}"><action android:name="android.intent.action.MAIN"/>'
                '<category android:name="android.intent.category.LAUNCHER"/></intent-filter>')

    manifest.write_text(f"""<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="check.alias">
      <uses-sdk android:minSdkVersion="30" android:targetSdkVersion="35"/>
      <application android:label="Alias">
        <activity android:name=".Wrong" android:exported="true">{launcher(0)}</activity>
        <activity android:name=".Disabled" android:enabled="false" android:exported="true">{launcher(2)}</activity>
        <activity android:name="{target}" android:exported="false"/>
        <activity-alias android:name=".Launch" android:exported="true" android:targetActivity="{target}">
          {launcher(1)}
        </activity-alias>
      </application>
    </manifest>""")
    subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk], check=True, timeout=10)
    with ZipFile(source) as original, ZipFile(apk, "a") as out:
        out.writestr("classes.dex", original.read("classes.dex"))
    return apk


def activity_stacks(folder):
    # Identical class names and request codes in all three packages catch cross-stack routing.
    fixture_apk(folder, local_jdk(), "steps")
    aapt, android = android_sdk()
    packages = ["dev.apksim.steps", "dev.apksim.two", "dev.apksim.three"]
    apks = [folder / "steps.apk"]
    for pkg in packages[1:]:
        apk = folder / (pkg + ".apk")
        subprocess.run([aapt, "link", "-I", android, "--manifest", ROOT / "scripts/shared-jvm/steps/AndroidManifest.xml",
                        "--rename-manifest-package", pkg, "-o", apk], check=True, timeout=10)
        with ZipFile(apk, "a") as out:
            out.write(folder / "steps/classes.dex", "classes.dex")
        apks.append(apk)
    workspace = folder / "stack desktop"
    prepare_apps(workspace, apks)
    roots = ("steps-0 ready", "two-0 ready", "three-0 ready")
    with shell_launch(folder, workspace, packages[0], roots) as (port, pid, shell, spid, log):
        procs = processes()
        assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]

        def send(command):
            assert ctl(shell, command) == "ok", command

        def tap(label):
            needle = f'text="{label}"'
            node = next(n for n in wait_for(port, needle).split("; ") if needle in n)
            x, y, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            send(f"tap {(x+r)//2} {(y+b)//2}")

        def check(depths, focused):
            expected = []
            for pkg, depth in zip(packages, depths):
                entries = ["dev.apksim.steps.Steps$Page"] * depth + ["dev.apksim.steps.Steps"]
                line = "; ".join(name + ("=resumed" if not i and focused is not None else "=stopped")
                                 for i, name in enumerate(entries))
                expected.append(line)
                assert wait_for(port, line, cmd="stack " + pkg) == line, ctl(port, "windows")
            if focused is not None:
                assert ctl(port, "stack") == expected[focused]
                assert ctl(port, "activity") == expected[focused].split("=")[0]
            # ViewRootImpl delivers focus through the looper after the lifecycle callbacks.
            deadline = time.monotonic() + 3
            while True:
                windows = ctl(port, "windows")
                active = [w for w in windows.split("; ") if " focused " in w]
                if focused is None:
                    if not active and "{resumed}" not in windows:
                        break
                elif len(active) == 1 and windows.count("{resumed}") == 3:
                    x = int(active[0].split("@")[1].split(",")[0])
                    if (x - 14) // 405 == focused:
                        break
                if time.monotonic() > deadline:
                    raise AssertionError(windows)
                time.sleep(.005)
            assert stats(port)["pid"] == pid

        def recent():
            wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
            send("recents")
            wait_for(shell, "mode=recents", cmd="state")
            time.sleep(.45)
            send("tap 616 410")
            wait_for(shell, f"Workspace:running:{port}:", cmd="state")

        check([0, 0, 0], 0)
        tap("steps-0 Open")
        wait_for(port, "steps-1 ready", *roots[1:])
        check([1, 0, 0], 0)
        tap("two-0 Open")
        wait_for(port, "two-1 ready")
        tap("two-1 Open")
        wait_for(port, "two-2 ready")
        check([1, 2, 0], 1)
        send("swipe 798 720 770 650 200")
        wait_for(port, "DecorView@419,56 367x610 focused", cmd="windows")
        send("swipe 490 73 510 93 200")
        wait_for(port, "DecorView@439,76 367x610 focused", cmd="windows")
        # This implicit launch fires after focus moves to the primary.
        tap("three-0 Later")
        send("tap 70 73")
        wait_for(port, "three-1 ready", "two-2 ready", "steps-1 ready")
        check([1, 2, 1], 0)
        send("home")
        wait_for(shell, "mode=home", cmd="state")
        check([1, 2, 1], None)
        recent()
        wait_for(port, "three-1 ready", "two-2 ready", "steps-1 ready")
        check([1, 2, 1], 0)
        send("back")
        wait_for(port, "steps-0 received cancel 40 started")
        check([0, 2, 1], 0)
        tap("two-2 Return")
        wait_for(port, "two-1 received two-2 41 started")
        check([0, 1, 1], 1)
        assert "DecorView@439,76 367x610 focused" in ctl(port, "windows")
        assert "target=activity" in ctl(port, "backgesture start 1 300 left")
        ctl(port, "backgesture commit")
        wait_for(port, "two-0 received cancel 40 started")
        check([0, 0, 1], 1)
        assert "DecorView@439,76 367x610 focused" in ctl(port, "windows")
        send("back")  # focused launcher goes Home with the third pane still nested
        recent()
        wait_for(port, "three-1 ready", "two-0 received cancel 40 started")
        check([0, 0, 1], 1)
        tap("three-1 Reset")
        wait_for(port, "three-0 reset")
        check([0, 0, 0], 2)
        for name in ("steps", "two", "three"):
            tap(name + "-0 Open")
            wait_for(port, name + "-1 ready")
        check([1, 1, 1], 2)
        time.sleep(3)
        idle = private_mb(pid)
        times = []
        for name in ("three", "two", "steps") * 2:
            for action, expected in (("1 Return", "-0 received " + name + "-1 40 started"), ("0 Open", "-1 ready")):
                start = time.monotonic()
                tap(name + "-" + action)
                while name + expected not in ctl(port, "nodes"):
                    if time.monotonic() - start > 3:
                        raise AssertionError(ctl(port, "windows"))
                    time.sleep(.002)
                times.append(1000 * (time.monotonic() - start))
        check([1, 1, 1], 0)
        assert ctl(port, "restart").startswith("ok")
        wait_for(port, *roots)
        check([0, 0, 0], 0)
        assert ctl(port, "windows").count("DecorView@") == 3
        # Finishing the primary's root must not cause the Host loop to exit with live guests.
        tap("two-0 Open")
        wait_for(port, "two-1 ready")
        tap("steps-0 Return")
        wait_for(port, "none", cmd="stack " + packages[0])
        wait_for(port, "two-1 ready", "three-0 ready")
        send("home")
        recent()
        wait_for(port, "two-1 ready", "three-0 ready")
        send("back")
        wait_for(port, "two-0 received cancel 40 started")
        tap("three-0 Return")
        wait_for(port, "none", cmd="stack " + packages[2])
        assert ctl(port, "windows").count("DecorView@") == 1
        tap("two-0 Open")
        wait_for(port, "two-1 ready")
        assert stats(port)["pid"] == pid
        assert ctl(port, "ui-tree fast").startswith("dev.apksim.steps.Steps$Page\x1d")
        print(f"Three independent stacks, JVM {pid}, idle at depth two {idle:.1f} MiB, "
              f"12 push/pop operations through nodes median {median(times):.2f} ms max {max(times):.2f} ms")


def cross_app(folder):
    fixture_apk(folder, local_jdk(), "crossapp")
    aapt, android = android_sdk()
    template = (ROOT / "scripts/shared-jvm/crossapp/AndroidManifest.xml").read_text()
    specs = [
        ("dev.apksim.crossalpha", "Alpha", "ALPHA"),
        ("dev.apksim.crossbeta", "Beta", "BETA"),
        ("dev.apksim.crossgamma", "Gamma", "GAMMA"),
    ]
    packages = [pkg for pkg, _, _ in specs]
    apks = [folder / "crossapp.apk"]
    for pkg, label, suffix in specs[1:]:
        manifest = folder / f"{pkg}.xml"
        manifest.write_text(
            template
            .replace("dev.apksim.crossalpha", pkg)
            .replace('android:label="Alpha"', f'android:label="{label}"')
            .replace("_ALPHA", f"_{suffix}")
        )
        apk = folder / f"{pkg}.apk"
        subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk],
                       check=True, timeout=10)
        with ZipFile(apk, "a") as out:
            out.write(folder / "crossapp/classes.dex", "classes.dex")
        apks.append(apk)
    workspace = folder / "crossapp desktop"
    prepare_apps(workspace, apks)
    roots = ("alpha ready", "beta ready", "gamma ready")
    root_cls = "dev.apksim.crossapp.CrossApp"
    worker_cls = "dev.apksim.crossapp.CrossApp$Worker"
    board_cls = "dev.apksim.crossapp.CrossApp$Board"
    with shell_launch(folder, workspace, packages[0], roots) as (port, pid, shell, spid, log):
        procs = processes()
        assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]

        def send(command):
            assert ctl(shell, command) == "ok", command

        def tap(label):
            needle = f'text="{label}"'
            node = next(n for n in wait_for(port, needle).split("; ") if needle in n)
            x, y, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            send(f"tap {(x+r)//2} {(y+b)//2}")

        def check_focus(expected_slot, expected_count=3, expected_bounds=None):
            deadline = time.monotonic() + 3
            while True:
                windows = ctl(port, "windows")
                active = [w for w in windows.split("; ") if " focused " in w]
                if expected_slot is None:
                    if not active and "{resumed}" not in windows:
                        break
                elif len(active) == 1 and windows.count("{resumed}") == expected_count:
                    if expected_bounds is not None:
                        bx, by, bw, bh = expected_bounds
                        if f"DecorView@{bx},{by} {bw}x{bh} focused " in active[0]:
                            break
                    else:
                        x = int(active[0].split("@")[1].split(",")[0])
                        if (x - 14) // 405 == expected_slot:
                            break
                if time.monotonic() > deadline:
                    raise AssertionError((expected_slot, expected_count, expected_bounds, windows))
                time.sleep(.005)
            assert stats(port)["pid"] == pid

        def check_stacks(expected):
            for pkg, line in zip(packages, expected):
                assert wait_for(port, line, cmd="stack " + pkg) == line, ctl(port, "windows")

        def check_trim(expected_pkg):
            offset = log.stat().st_size
            assert ctl(port, "memory moderate") == "ok"
            deadline = time.monotonic() + 3
            while f"[tiles] checked {expected_pkg}" not in log.read_bytes()[offset:].decode(errors="replace"):
                if time.monotonic() > deadline:
                    raise AssertionError(f"no [tiles] checked {expected_pkg}")
                time.sleep(.005)

        def recent():
            wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
            send("recents")
            wait_for(shell, "mode=recents", cmd="state")
            time.sleep(.45)
            send("tap 616 410")
            wait_for(shell, f"Workspace:running:{port}:", cmd="state")

        all_roots = [f"{root_cls}=resumed"] * 3
        check_stacks(all_roots)
        check_focus(0)
        check_trim(packages[0])

        # 1. Primary (Alpha) -> Guest (Beta) explicit startActivityForResult, plus move/resize persistence & snapshot isolation.
        tap("alpha ExpNext")
        wait_for(port,
                 f"worker=beta calling={packages[0]} ca={packages[0]}/{root_cls} "
                 f"ref=android-app://{packages[0]} ask=alpha-exp-1",
                 "beta ready", "gamma ready")
        check_stacks([f"{worker_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed", f"{root_cls}=resumed"])
        check_focus(0)
        check_trim(packages[1])
        send("swipe 394 721 366 651 200")
        check_focus(0, expected_bounds=(14, 56, 367, 610))
        send("swipe 100 73 120 93 200")
        check_focus(0, expected_bounds=(34, 76, 367, 610))
        tap("beta Return")
        wait_for(port, f"alpha got from-beta:alpha-exp-1 from={packages[1]} tag=snap-beta b0=1 req=51 phase=started n=1")
        check_stacks(all_roots)
        check_focus(0, expected_bounds=(34, 76, 367, 610))
        check_trim(packages[0])
        send("tap 361 93")  # Tile all from slot 0's moved/resized caption
        check_focus(0, expected_bounds=(14, 56, 395, 680))

        # 2. Guest (Beta) -> Primary (Alpha) implicit startActivityForResult.
        tap("beta ImpOther")
        wait_for(port,
                 f"worker=alpha calling={packages[1]} ca={packages[1]}/{root_cls} "
                 f"ref=android-app://{packages[1]} ask=beta-impo-1")
        check_stacks([f"{root_cls}=resumed", f"{worker_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed"])
        check_focus(1)
        check_trim(packages[0])
        tap("alpha Return")
        wait_for(port, f"beta got from-alpha:beta-impo-1 from={packages[0]} tag=snap-alpha b0=1 req=52 phase=started n=1")
        check_stacks(all_roots)
        check_focus(1)
        check_trim(packages[1])

        # 3. Guest (Beta) -> Guest (Gamma) explicit & implicit startActivityForResult.
        tap("beta ExpNext")
        wait_for(port,
                 f"worker=gamma calling={packages[1]} ca={packages[1]}/{root_cls} "
                 f"ref=android-app://{packages[1]} ask=beta-exp-2")
        check_stacks([f"{root_cls}=resumed", f"{worker_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed"])
        check_focus(1)
        tap("gamma Return")
        wait_for(port, f"beta got from-gamma:beta-exp-2 from={packages[2]} tag=snap-gamma b0=1 req=51 phase=started n=2")
        tap("beta ImpNext")
        wait_for(port,
                 f"worker=gamma calling={packages[1]} ca={packages[1]}/{root_cls} "
                 f"ref=android-app://{packages[1]} ask=beta-imp-3")
        check_focus(1)
        tap("gamma Return")
        wait_for(port, f"beta got from-gamma:beta-imp-3 from={packages[2]} tag=snap-gamma b0=1 req=52 phase=started n=3")
        check_stacks(all_roots)

        # 4. Chained 3-app nested launch: Alpha -> Beta -> Gamma -> returns to Beta -> returns to Alpha.
        tap("alpha ExpNext")
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-2")
        tap("beta Chain")
        wait_for(port,
                 f"worker=gamma calling={packages[1]} ca={packages[1]}/{worker_cls} "
                 f"ref=android-app://{packages[1]} ask=chain-beta")
        check_stacks([f"{worker_cls}=resumed; {worker_cls}=stopped; {root_cls}=stopped",
                      f"{root_cls}=resumed", f"{root_cls}=resumed"])
        check_focus(0)
        check_trim(packages[2])
        tap("gamma Return")
        wait_for(port, f"beta child=from-gamma:chain-beta from={packages[2]} req=61 phase=started")
        check_stacks([f"{worker_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed", f"{root_cls}=resumed"])
        check_focus(0)
        tap("beta Return")
        wait_for(port,
                 f"alpha got from-beta:alpha-exp-2+from-gamma:chain-beta from={packages[1]} "
                 "tag=snap-beta b0=1 req=51 phase=started n=2")
        check_stacks(all_roots)
        check_focus(0)

        # 5. FLAG_ACTIVITY_FORWARD_RESULT: normal, NEW_TASK cross-slot, and refused Secret.
        tap("alpha Fwd")
        wait_for(port,
                 f"worker=gamma calling={packages[0]} ca={packages[0]}/{root_cls} "
                 f"ref=android-app://{packages[1]} ask=alpha-fwd-3->fwd")
        check_stacks([f"{worker_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed", f"{root_cls}=resumed"])
        check_focus(0)
        check_trim(packages[2])
        tap("gamma Return")
        wait_for(port, f"alpha got from-gamma:alpha-fwd-3->fwd from={packages[2]} tag=snap-gamma b0=1 req=53 phase=started n=3")
        check_stacks(all_roots)
        tap("alpha FwdNew")
        wait_for(port, "alpha got cancel from=none req=57", "n=4",
                 f"worker=gamma calling=none ca=none ref=android-app://{packages[1]} ask=alpha-fwdnt-4->fwd")
        check_stacks([f"{root_cls}=resumed", f"{root_cls}=resumed", f"{worker_cls}=resumed; {root_cls}=stopped"])
        check_focus(2)
        tap("gamma Close")
        check_stacks(all_roots)
        tap("alpha FwdSec")
        wait_for(port, "alpha got cancel from=none req=58", "n=5")
        assert "SECRET OPENED" not in ctl(port, "nodes")
        check_stacks(all_roots)

        # 6. Non-exported refusal: explicit AND implicit Secret launches from Alpha -> Beta and Beta -> Alpha.
        tap("alpha SecExp")
        wait_for(port, "alpha got cancel from=none req=54", "n=6")
        assert "SECRET OPENED" not in ctl(port, "nodes")
        tap("alpha SecImp")
        wait_for(port, "alpha got cancel from=none req=55", "n=7")
        assert "SECRET OPENED" not in ctl(port, "nodes")
        tap("beta SecExp")
        wait_for(port, "beta got cancel from=none req=54", "n=4")
        assert "SECRET OPENED" not in ctl(port, "nodes")
        tap("beta SecImp")
        wait_for(port, "beta got cancel from=none req=55", "n=5")
        assert "SECRET OPENED" not in ctl(port, "nodes")
        check_stacks(all_roots)

        # 7. FLAG_ACTIVITY_NEW_TASK & singleTask cross-slot launches, same-slot singleTask+forResult, and empty-slot revival.
        tap("alpha BoardRes")
        wait_for(port, "alpha got cancel from=none req=56", "n=8",
                 f"board=beta calling=none ref=android-app://{packages[0]} msg=alpha-nt-5 new=0")
        check_stacks([f"{root_cls}=resumed", f"{board_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed"])
        check_focus(1)
        check_trim(packages[1])
        # Gamma sends the second singleTask launch to Beta's Board: verifies onNewIntent mReferrer update and raise.
        tap("gamma BoardOther")
        wait_for(port, f"board=beta calling=none ref=android-app://{packages[2]} msg=gamma-sto-1 new=1")
        check_stacks([f"{root_cls}=resumed", f"{board_cls}=resumed; {root_cls}=stopped", f"{root_cls}=resumed"])
        check_focus(1)
        tap("beta BoardClose")
        check_stacks(all_roots)
        # Beta.Worker running on slot 0 launches Alpha.Board (singleTask, homeTask == source) for result.
        tap("alpha ExpNext")
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-6")
        tap("beta PeerBoard")
        wait_for(port, f"board=alpha calling=none ref=android-app://{packages[1]} msg=worker-beta new=0")
        check_stacks([f"{board_cls}=resumed; {worker_cls}=stopped; {root_cls}=stopped",
                      f"{root_cls}=resumed", f"{root_cls}=resumed"])
        check_focus(0)
        tap("alpha BoardClose")
        wait_for(port, "beta child=cancel req=62")
        tap("beta Return")
        wait_for(port, f"alpha got from-beta:alpha-exp-6+cancel from={packages[1]} tag=snap-beta b0=1 req=51 phase=started n=9")
        check_stacks(all_roots)
        tap("gamma Finish")
        assert wait_for(port, "none", cmd="stack " + packages[2]) == "none"
        assert ctl(port, "windows").count("DecorView@") == 2
        tap("alpha Revive")
        wait_for(port, f"board=gamma calling=none ref=android-app://{packages[0]} msg=alpha-rev-7 new=0")
        check_stacks([f"{root_cls}=resumed", f"{root_cls}=resumed", f"{board_cls}=resumed"])
        check_focus(2, expected_count=3, expected_bounds=(824, 56, 395, 680))
        assert ctl(port, "windows").count("DecorView@") == 3
        check_trim(packages[2])

        # 8. Back, predictive back, Home + Recents mid-flight, and restart.
        tap("alpha ExpNext")
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-8")
        check_focus(0)
        send("back")
        wait_for(port, "alpha got cancel from=none req=51 phase=started n=10")
        check_focus(0)
        tap("alpha ExpNext")
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-9")
        check_focus(0)
        assert "target=activity" in ctl(port, "backgesture start 1 300 left")
        ctl(port, "backgesture commit")
        wait_for(port, "alpha got cancel from=none req=51 phase=started n=11")
        check_focus(0)
        tap("alpha ExpNext")
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-10")
        check_focus(0)
        send("home")
        wait_for(shell, "mode=home", cmd="state")
        check_focus(None)
        recent()
        wait_for(port, f"worker=beta calling={packages[0]}", "ask=alpha-exp-10")
        check_focus(0)
        tap("beta Return")
        wait_for(port, f"alpha got from-beta:alpha-exp-10 from={packages[1]} tag=snap-beta b0=1 req=51 phase=started n=12")
        assert ctl(port, "restart").startswith("ok")
        wait_for(port, *roots)
        check_stacks(all_roots)
        check_focus(0)
        assert ctl(port, "windows").count("DecorView@") == 3

        # 9. Idle footprint and 12 timed cross-app open/return round trips.
        time.sleep(3)
        idle = private_mb(pid)
        assert idle > 0
        times = []
        pairs = [("alpha", "beta", packages[1]), ("beta", "gamma", packages[2]), ("gamma", "alpha", packages[0])]
        for cycle in range(1, 5):
            for src, dst, dst_pkg in pairs:
                start = time.monotonic()
                tap(f"{src} ExpNext")
                expected_worker = f"worker={dst} calling=dev.apksim.cross{src}"
                expected_ask = f"ask={src}-exp-{cycle}"
                while True:
                    nodes = ctl(port, "nodes")
                    if expected_worker in nodes and expected_ask in nodes:
                        break
                    if time.monotonic() - start > 3:
                        raise AssertionError((src, dst, cycle, ctl(port, "windows")))
                    time.sleep(.002)
                tap(f"{dst} Return")
                expected_got = f"{src} got from-{dst}:{src}-exp-{cycle} from={dst_pkg}"
                while expected_got not in ctl(port, "nodes"):
                    if time.monotonic() - start > 3:
                        raise AssertionError((src, dst, cycle, ctl(port, "windows")))
                    time.sleep(.002)
                times.append(1000 * (time.monotonic() - start))
        check_stacks(all_roots)
        print(f"Cross-app shared JVM {pid}, idle {idle:.1f} MiB, "
              f"12 cross-app round trips median {median(times):.2f} ms max {max(times):.2f} ms", flush=True)


def ipc_check(folder):
    jdk = local_jdk()
    fixture_apk(folder, jdk, "ipc")
    aapt, android = android_sdk()
    template = (ROOT / "scripts/shared-jvm/ipc/AndroidManifest.xml").read_text()
    specs = [
        ("dev.apksim.ipcalpha", "Alpha"),
        ("dev.apksim.ipcbeta", "Beta"),
        ("dev.apksim.ipcgamma", "Gamma"),
    ]
    apks = []
    for i, (pkg, label) in enumerate(specs):
        manifest = folder / f"{pkg}.xml"
        manifest.write_text(
            template
            .replace("dev.apksim.ipcalpha", pkg)
            .replace('android:label="Alpha"', f'android:label="{label}"')
            .replace("_OWN", "_" + label.upper())
            .replace("_NEXT", "_" + specs[(i + 1) % 3][1].upper())
        )
        apk = folder / f"{pkg}.apk"
        subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk],
                       check=True, timeout=10)
        with ZipFile(apk, "a") as out:
            out.write(folder / "ipc/classes.dex", "classes.dex")
        # Beta and Gamma are one developer's, so Beta gets Gamma's signature permission. Alpha gets neither's.
        key = folder / ("one.p12" if label == "Alpha" else "two.p12")
        if not key.exists():
            subprocess.run([f"{jdk}/bin/keytool", "-genkeypair", "-keystore", key, "-storepass", "android", "-alias", "key",
                            "-keyalg", "EC", "-dname", f"CN={key.stem}"], check=True, timeout=20, capture_output=True)
        subprocess.run([f"{jdk}/bin/java", "-jar", aapt.parent / "lib/apksigner.jar", "sign", "--ks", key,
                        "--ks-pass", "pass:android", "--min-sdk-version", "30", apk], check=True, timeout=20)
        apks.append(apk)
    workspace = folder / "ipc desktop"
    prepare_apps(workspace, apks)
    roots = ("alpha ready", "beta ready", "gamma ready")
    with shell_launch(folder, workspace, specs[0][0], roots) as (port, pid, shell, spid, log):
        procs = processes()
        assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]

        def send(command):
            assert ctl(shell, command) == "ok", command

        def tap(label):
            needle = f'text="{label}"'
            node = next(n for n in wait_for(port, needle).split("; ") if needle in n)
            x, y, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            send(f"tap {(x+r)//2} {(y+b)//2}")

        nodes = wait_for(port, "alpha ready", "beta ready", "gamma ready")
        uids = {}
        for name in ("alpha", "beta", "gamma"):
            m = re.search(rf"{name} ready uid=(\d+) pOrder=(true|false)", nodes)
            assert m and m[2] == "true", (name, nodes)
            uids[name] = int(m[1])
        assert len(set(uids.values())) == 3 and all(10000 <= u <= 19999 for u in uids.values()), uids

        # 1. Exported EchoService: distinct calling UID, clear/restoreCallingIdentity, 1,000-call bench,
        #    FLAG_ONEWAY + bidirectional callback IBinder, ParcelFileDescriptor pipe, PrivateService refusal,
        #    and startService / stopService lifecycle on guest.
        tap("alpha BindNext")
        wait_for(port, f"alpha echo:beta:hi-alpha:uid={uids['alpha']}:clr={uids['beta']}:rst={uids['alpha']}")

        tap("alpha Bench")
        bench_nodes = wait_for(port, "alpha bench=1000 meanUs=")
        mean_us = float(re.search(r"alpha bench=1000 meanUs=([0-9.]+)", bench_nodes)[1])

        tap("alpha OnewayPfd")
        wait_for(port,
                 f"alpha owpfd=ok pfd=pfd:pipe-alpha cb:ping-alpha->beta:uid={uids['beta']}",
                 "beta rx svc=idle ow=1:ping-alpha")

        tap("alpha BindPriv")
        wait_for(port, "alpha privSvc=denied")

        tap("alpha SvcStart")
        wait_for(port, "alpha svcStart=beta", "beta rx svc=started:go-alpha:1")
        tap("alpha SvcStop")
        wait_for(port, "alpha svcStop=true", "beta rx svc=stopped:1")

        # 2. ContentProviders (primary <-> guest & guest <-> guest) + PrivateProvider URI grant/revoke & Intent grant.
        tap("alpha ProvPub")
        wait_for(port, f"alpha pub=ok ins=true rows=2 qUid={uids['alpha']} file=file-beta:uid={uids['alpha']}")
        tap("beta ProvPub")
        wait_for(port, f"beta pub=ok ins=true rows=2 qUid={uids['beta']} file=file-gamma:uid={uids['beta']}")
        tap("gamma ProvPub")
        wait_for(port, f"gamma pub=ok ins=true rows=2 qUid={uids['gamma']} file=file-alpha:uid={uids['gamma']}")

        tap("alpha ProvPriv")
        wait_for(port, "alpha privProv=denied")
        tap("beta GrantOther")
        wait_for(port, "beta granted=alpha")
        tap("alpha ProvPriv")
        wait_for(port, f"alpha privProv=ok:priv-beta:1:uid={uids['alpha']}")
        tap("beta RevokeOther")
        wait_for(port, "beta revoked=alpha")
        tap("alpha ProvPriv")
        wait_for(port, "alpha privProv=denied")

        tap("beta IntentGrant")
        wait_for(port, f"gamma grantScreen=ok:priv-beta:2:uid={uids['gamma']}")
        tap("gamma GrantClose")
        wait_for(port, "gamma pub=ok")

        # A call's bundles: each app gets its own copy of the Parcelable, and binders that run as the other app.
        for button, name in (("CallNote", "call"), ("ClientNote", "client")):
            for me, peer in (("alpha", "beta"), ("beta", "gamma"), ("gamma", "alpha")):
                tap(f"{me} {button}")
                wait_for(port, f"{me} {name}=hi-{me}@{peer} mine={uids[peer]}>{uids[me]} theirs={uids[me]}>{uids[peer]}")

        # The result extras of an ordered broadcast, which every app's receiver reads and adds to.
        tap("beta BcNote")
        wait_for(port, "beta ordered=hi+alpha+beta+gamma.")

        # Permissions: a normal one is held, a signature one between two apps of one signer, a system one never.
        tap("alpha Perms")
        wait_for(port, "alpha perms normal=yes signature=denied system=denied self=false")
        tap("beta Perms")
        wait_for(port, "beta perms normal=yes signature=yes system=denied self=true")
        tap("gamma Perms")
        wait_for(port, "gamma perms normal=yes signature=denied system=denied self=false")

        # An activity's permission, and the binders in its intent and its result.
        tap("alpha Token")
        wait_for(port, f"beta NormalScreen token={uids['beta']}>{uids['alpha']}")
        tap("beta Return")
        wait_for(port, f"alpha token1={uids['alpha']}>{uids['beta']}")
        tap("alpha SigToken")
        wait_for(port, "alpha token2=cancelled")
        tap("beta SigToken")
        wait_for(port, f"gamma SignatureScreen token={uids['gamma']}>{uids['beta']}")
        tap("gamma Return")
        wait_for(port, f"beta token2={uids['beta']}>{uids['gamma']}")
        tap("beta Unasked")
        wait_for(port, "beta token3=cancelled")

        # 3. Broadcasts: RECEIVER_EXPORTED vs RECEIVER_NOT_EXPORTED, setPackage scoping, manifest <receiver>.
        tap("alpha BcAll")
        wait_for(port, "alpha rx svc=idle ow=0:none bcE=1:alpha bcN=1",
                 "bcE=1:alpha bcN=0 bcM=0:none", "gamma rx svc=idle ow=0:none bcE=1:alpha bcN=0")
        tap("alpha BcPkg")
        wait_for(port, "bcE=2:alpha-pkg bcN=0")
        bc_nodes = ctl(port, "nodes")
        assert "alpha rx svc=idle ow=0:none bcE=1:alpha bcN=1" in bc_nodes, bc_nodes
        assert "gamma rx svc=idle ow=0:none bcE=1:alpha bcN=0" in bc_nodes, bc_nodes
        tap("alpha BcMan")
        wait_for(port, "bcM=1:alpha-man")
        bc_nodes = ctl(port, "nodes")
        assert "alpha rx svc=idle ow=0:none bcE=1:alpha bcN=1 bcM=0:none" in bc_nodes, bc_nodes
        assert "gamma rx svc=idle ow=0:none bcE=1:alpha bcN=0 bcM=0:none" in bc_nodes, bc_nodes

        # 4. Guest JobScheduler (default namespace + named forNamespace("sync"), automatic tick + jobs run).
        tap("beta SchedJobs")
        wait_for(port, "beta sched=ok nsOk=true")
        wait_for(port, "103:auto", "jOk=true")
        jobs_list = ctl(port, "jobs")
        assert "101" in jobs_list and "102" in jobs_list, jobs_list
        assert "ran job 101" in ctl(port, "jobs run dev.apksim.ipcbeta 101")
        assert "ran job 102" in ctl(port, "jobs run dev.apksim.ipcbeta 102")
        wait_for(port, "101:def", "102:sync", "jOk=true")

        assert stats(port)["pid"] == pid
        time.sleep(2)
        idle = private_mb(pid)
        assert idle > 0
        print(f"IPC shared JVM {pid}, idle {idle:.1f} MiB, "
              f"1000 Binder calls mean {mean_us:.2f} us/call", flush=True)


def tasks_check(folder):
    fixture_apk(folder, local_jdk(), "tasks")
    aapt, android = android_sdk()
    template = (ROOT / "scripts/shared-jvm/tasks/AndroidManifest.xml").read_text()
    specs = [
        ("dev.apksim.tasksalpha", "Alpha"),
        ("dev.apksim.tasksbeta", "Beta"),
    ]
    apks = [folder / "tasks.apk"]
    for pkg, label in specs[1:]:
        manifest = folder / f"{pkg}.xml"
        manifest.write_text(
            template
            .replace("dev.apksim.tasksalpha", pkg)
            .replace('android:label="Alpha"', f'android:label="{label}"')
        )
        apk = folder / f"{pkg}.apk"
        subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk],
                       check=True, timeout=10)
        with ZipFile(apk, "a") as out:
            out.write(folder / "tasks/classes.dex", "classes.dex")
        apks.append(apk)
    workspace = folder / "tasks desktop"
    prepare_apps(workspace, apks)
    roots = ("alpha root tid=", "beta root tid=")
    with shell_launch(folder, workspace, specs[0][0], roots) as (port, pid, shell, spid, log):
        procs = processes()
        assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]

        def send(command):
            assert ctl(shell, command) == "ok", command

        def tap(label):
            needle = f'text="{label}"'
            node = next(n for n in wait_for(port, needle).split("; ") if needle in n)
            x, y, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            send(f"tap {(x+r)//2} {(y+b)//2}")

        def focus_root(caption_x):
            send(f"tap {caption_x} 73")

        def wait_task_gone(tid):
            deadline = time.monotonic() + 3
            while f"id={tid} " in ctl(port, "tasks"):
                if time.monotonic() > deadline:
                    raise AssertionError((tid, ctl(port, "tasks")))
                time.sleep(.01)

        def parse_cards(raw):
            cards = []
            if raw == "none" or not raw:
                return cards
            for item in raw.split("; "):
                m = re.match(r"^([^:]+(?::\d+)?):(\d+):(-?\d+),(-?\d+):(.*)$", item)
                assert m, f"unparsed recents card: {item!r} in {raw!r}"
                cards.append({
                    "key": m[1], "task_id": int(m[2]),
                    "cx": int(m[3]), "cy": int(m[4]), "label": m[5],
                })
            return cards

        wait_for(port, "alpha root tid=", "beta root tid=")
        tap("alpha Refresh")
        deadline = time.monotonic() + 3
        while not re.search(r"alpha root tid=\d+ appTasks=\d+ ids=[0-9,]+ refreshed", ctl(port, "nodes")):
            if time.monotonic() > deadline:
                raise AssertionError(ctl(port, "nodes"))
            time.sleep(.01)
        tap("beta Refresh")
        deadline = time.monotonic() + 3
        while True:
            nodes = ctl(port, "nodes")
            if re.search(r"beta root tid=\d+ appTasks=\d+ ids=[0-9,]+ refreshed", nodes):
                break
            if time.monotonic() > deadline:
                raise AssertionError(nodes)
            time.sleep(.01)
        m_a = re.search(r"alpha root tid=(\d+) appTasks=(\d+) ids=([0-9,]+)", nodes)
        m_b = re.search(r"beta root tid=(\d+) appTasks=(\d+) ids=([0-9,]+)", nodes)
        assert m_a and m_b, nodes
        alpha_tid, beta_tid = int(m_a[1]), int(m_b[1])
        assert alpha_tid != beta_tid, (alpha_tid, beta_tid)
        assert int(m_a[2]) == 1 and m_a[3] == str(alpha_tid), m_a.groups()
        assert int(m_b[2]) == 1 and m_b[3] == str(beta_tid), m_b.groups()

        # 1. documentLaunchMode="intoExisting": doc://1 spawns, re-launch reuses & raises, doc://2 spawns another.
        tap("alpha Doc1")
        n = wait_for(port, "alpha-doc1 tid=")
        doc1_tid = int(re.search(r"alpha-doc1 tid=(\d+)", n)[1])
        assert doc1_tid not in (alpha_tid, beta_tid), (alpha_tid, beta_tid, doc1_tid)
        focus_root(50)
        tap("alpha Doc1")
        n = wait_for(port, f"alpha-doc1 tid={doc1_tid}")
        assert ctl(port, f"stack {doc1_tid}").startswith("dev.apksim.tasks.TasksApp$DocExisting=resumed")

        focus_root(50)
        tap("alpha Doc2")
        n = wait_for(port, "alpha-doc2 tid=")
        doc2_tid = int(re.search(r"alpha-doc2 tid=(\d+)", n)[1])
        assert doc2_tid not in (alpha_tid, beta_tid, doc1_tid), (doc1_tid, doc2_tid)

        # 2. documentLaunchMode="always" + Back closes dynamic task root cleanly (does NOT go Home).
        focus_root(50)
        tap("alpha DocAlways")
        n = wait_for(port, "alpha-alw1 tid=")
        alw1_tid = int(re.search(r"alpha-alw1 tid=(\d+)", n)[1])
        assert alw1_tid not in (alpha_tid, beta_tid, doc1_tid, doc2_tid)
        send("back")
        wait_task_gone(alw1_tid)
        assert ctl(shell, "state").startswith("mode=app "), ctl(shell, "state")

        # 3. FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_MULTIPLE_TASK + AppTask.finishAndRemoveTask().
        focus_root(50)
        tap("alpha MultiTask")
        n = wait_for(port, "alpha-mul1 tid=")
        mul1_tid = int(re.search(r"alpha-mul1 tid=(\d+)", n)[1])
        assert mul1_tid not in (alpha_tid, beta_tid, doc1_tid, doc2_tid, alw1_tid)
        tap("alpha-mul1 Remove")
        wait_task_gone(mul1_tid)

        # 4. Distinct taskAffinity="dev.apksim.tasks.tools" + NEW_TASK spawns & reuses; setExcludeFromRecents(true).
        focus_root(50)
        tap("alpha Tools")
        n = wait_for(port, "alpha-tools tid=")
        tools_tid = int(re.search(r"alpha-tools tid=(\d+)", n)[1])
        assert tools_tid not in (alpha_tid, beta_tid, doc1_tid, doc2_tid)
        focus_root(50)
        tap("alpha Tools")
        wait_for(port, f"alpha-tools tid={tools_tid}")
        assert ctl(port, f"stack {tools_tid}").startswith("dev.apksim.tasks.TasksApp$ToolsPage=resumed")
        tap("alpha-tools Exclude")
        wait_for(port, f"alpha-tools tid={tools_tid}", "excl=1")

        # 5. Package-scoped getAppTasks() + AppTask.moveToFront().
        focus_root(1100)
        tap("beta Refresh")
        wait_for(port, f"beta root tid={beta_tid} appTasks=1 ids={beta_tid}")
        focus_root(50)
        tap("alpha Refresh")
        expected_alpha_ids = ",".join(str(x) for x in sorted((alpha_tid, doc1_tid, doc2_tid, tools_tid)))
        wait_for(port, f"alpha root tid={alpha_tid} appTasks=4 ids={expected_alpha_ids}")
        tap("alpha FrontDoc1")
        wait_for(port, f"frontDoc1=true")
        deadline = time.monotonic() + 3
        while not ctl(port, "activity").endswith("TasksApp$DocExisting"):
            if time.monotonic() > deadline:
                raise AssertionError(ctl(port, "windows"))
            time.sleep(.01)

        # 6. Real Mac Shell Per-Task Recents: excluded task hidden, tap non-focused card to focus,
        #    swipe UP single task card to close ONLY that task while siblings stay alive in same JVM!
        shell_tasks = wait_for(shell, f"{tools_tid}:dev.apksim.tasksalpha:1:1:", cmd="tasks")
        assert f"{doc1_tid}:dev.apksim.tasksalpha:" in shell_tasks, shell_tasks
        assert f"{doc2_tid}:dev.apksim.tasksalpha:" in shell_tasks, shell_tasks

        send("home")
        wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
        send("recents")
        wait_for(shell, "mode=recents", cmd="state")
        time.sleep(.45)
        cards = parse_cards(ctl(shell, "recents-cards"))
        card_tids = [c["task_id"] for c in cards]
        assert tools_tid not in card_tids, cards
        assert set(card_tids) == {alpha_tid, beta_tid, doc1_tid, doc2_tid}, cards
        assert card_tids[-1] == doc1_tid, cards

        # Swipe right in Recents to bring a non-focused card on-screen, then tap it to focus & resume.
        target = next((c for c in reversed(cards[:-1]) if 60 <= c["cx"] <= 1170), None)
        if target is None:
            send("swipe 220 410 1000 410 200")
            time.sleep(.45)
            cards = parse_cards(ctl(shell, "recents-cards"))
            target = next(c for c in reversed(cards[:-1]) if 60 <= c["cx"] <= 1170)
        send(f"tap {target['cx']} {target['cy']}")
        wait_for(shell, f"mode=app front=Workspace apps=Workspace:running:{port}:", cmd="state")
        assert stats(port)["pid"] == pid
        wait_for(shell, f"{target['task_id']}:", cmd="tasks")
        # Confirm target task became focused (last in shell tasks z-order).
        deadline = time.monotonic() + 3
        while True:
            tlist = ctl(shell, "tasks").split("; ")
            if tlist and tlist[-1].startswith(f"{target['task_id']}:"):
                break
            if time.monotonic() > deadline:
                raise AssertionError((target, tlist))
            time.sleep(.01)

        # Focus doc2_tid so it is centered in Recents, then swipe UP to close ONLY doc2_tid.
        assert ctl(port, f"task focus {doc2_tid}") == "ok"
        deadline = time.monotonic() + 3
        while not ctl(shell, "tasks").split("; ")[-1].startswith(f"{doc2_tid}:"):
            if time.monotonic() > deadline:
                raise AssertionError(ctl(shell, "tasks"))
            time.sleep(.01)
        send("home")
        wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
        send("recents")
        wait_for(shell, "mode=recents", cmd="state")
        time.sleep(.45)
        cards = parse_cards(ctl(shell, "recents-cards"))
        doc2_card = next(c for c in cards if c["task_id"] == doc2_tid)
        send(f"swipe {doc2_card['cx']} {doc2_card['cy']} {doc2_card['cx']} {max(40, doc2_card['cy'] - 300)} 200")
        deadline = time.monotonic() + 3
        while any(c["task_id"] == doc2_tid for c in parse_cards(ctl(shell, "recents-cards"))):
            if time.monotonic() > deadline:
                raise AssertionError(ctl(shell, "recents-cards"))
            time.sleep(.02)
        assert ctl(shell, f"open-task {alpha_tid}") == "ok"
        wait_for(shell, f"mode=app front=Workspace apps=Workspace:running:{port}:", cmd="state")
        assert stats(port)["pid"] == pid
        wait_task_gone(doc2_tid)
        assert ctl(port, f"stack {doc1_tid}") != "none"
        assert ctl(port, f"stack {beta_tid}") != "none"
        focus_root(1100)
        tap("beta Refresh")
        wait_for(port, f"beta root tid={beta_tid} appTasks=1 ids={beta_tid}")

        time.sleep(2)
        idle = private_mb(pid)
        assert idle > 0
        print(f"Multi-task & per-task Recents JVM {pid}, idle {idle:.1f} MiB, "
              f"distinct taskIds ({alpha_tid},{beta_tid},{doc1_tid},{doc2_tid},{tools_tid})", flush=True)


def isolation_check(folder):
    aapt, android = android_sdk()
    jdk = local_jdk()
    manifest_tpl = (ROOT / "scripts/shared-jvm/isolation/AndroidManifest.xml").read_text()
    java_tpl = (ROOT / "scripts/shared-jvm/isolation/IsolationApp.java").read_text()
    specs = [
        ("dev.apksim.isoalpha", "Alpha", '<uses-permission android:name="android.permission.VIBRATE" />'),
        ("dev.apksim.isobeta", "Beta", ""),
        ("dev.apksim.isogamma", "Gamma", ""),
    ]
    apks = []
    for pkg, label, extra_perms in specs:
        out = folder / pkg
        src_dir = out / "src"
        src_dir.mkdir(parents=True)
        manifest = out / "AndroidManifest.xml"
        manifest.write_text(
            manifest_tpl
            .replace("dev.apksim.isoalpha", pkg)
            .replace('android:label="Alpha"', f'android:label="{label}"')
            .replace("<!-- EXTRA_PERMS -->", extra_perms)
        )
        if label == "Gamma":  # its launcher is a splash, its main screen private
            text = manifest.read_text()
            assert text.count('".IsolationApp" android:exported="true"') == 1
            manifest.write_text(text.replace(
                '".IsolationApp" android:exported="true"', '".IsolationApp$Splash" android:exported="true"').replace(
                '    <activity android:name=".IsolationApp$SecretScreen"',
                '    <activity android:name=".IsolationApp" android:exported="false" />\n'
                '    <activity android:name=".IsolationApp$SecretScreen"'))
        java_file = src_dir / "IsolationApp.java"
        java_file.write_text(java_tpl.replace("package dev.apksim.isoalpha;", f"package {pkg};", 1))
        apk = folder / f"{pkg}.apk"
        subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk],
                       check=True, timeout=10)
        subprocess.run([f"{jdk}/bin/javac", "-J-Xmx96m", "-J-XX:ActiveProcessorCount=2", "-J-XX:+UseSerialGC",
                        "-J-XX:TieredStopAtLevel=1", "--release", "11", "-cp", android, "-d", out, java_file,
                        ROOT / "scripts/shared-jvm/isolation/shared/Shared.java"],
                       check=True, timeout=30)
        subprocess.run([f"{jdk}/bin/java", "-Xmx150m", "-XX:ActiveProcessorCount=2", "-XX:+UseSerialGC",
                        "-XX:TieredStopAtLevel=1", "-cp", aapt.parent / "lib/d8.jar", "com.android.tools.r8.D8",
                        "--release", "--min-api", "30", "--output", out, *sorted(out.rglob("*.class"))],
                       check=True, timeout=30)
        with ZipFile(apk, "a") as z:
            z.write(out / "classes.dex", "classes.dex")
        apks.append(apk)
    workspace = folder / "isolation desktop"
    prepare_apps(workspace, apks)
    roots = ("alpha ready", "beta ready", "gamma ready")
    with shell_launch(folder, workspace, specs[0][0], roots) as (port, pid, shell, spid, log):
        procs = processes()
        assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]

        def send(command):
            assert ctl(shell, command) == "ok", command

        def tap(label):
            needle = f'text="{label}"'
            node = next(n for n in wait_for(port, needle).split("; ") if needle in n)
            x, y, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            send(f"tap {(x+r)//2} {(y+b)//2}")

        def wait_log(offset, *needles):
            deadline = time.monotonic() + 5
            while True:
                text = log.read_bytes()[offset:].decode(errors="replace")
                if all(n in text for n in needles):
                    return text
                if time.monotonic() > deadline:
                    raise AssertionError((needles, text[-2000:]))
                time.sleep(.02)

        # 1. Virtual UIDs, getOpPackageName, getPackagesForUid, getNameForUid, checkSelfPermission.
        # Refresh alpha after desktop install activates DesktopIpc (beta & gamma already verified in onCreate).
        wait_for(port, "alpha ready", "beta ready", "gamma ready")
        tap("alpha CheckUid")
        nodes = wait_for(port, "alpha ready", "sc=false", "beta ready", "gamma ready")
        # Ensure alpha specifically updated to sc=false before regex verification.
        deadline = time.monotonic() + 3
        while not re.search(r"alpha ready uid=\d+ .* sc=false", nodes):
            if time.monotonic() > deadline:
                raise AssertionError(nodes)
            time.sleep(.02)
            nodes = ctl(port, "nodes")
        uids = {}
        for short, (pkg, _, _) in zip(("alpha", "beta", "gamma"), specs):
            exp_vib = "true" if short == "alpha" else "false"
            m = re.search(
                rf"{short} ready uid=(\d+) op={re.escape(pkg)} name={re.escape(pkg)} "
                rf"pkgs=\[{re.escape(pkg)}\] net=true vib={exp_vib} cam=false sc=false",
                nodes,
            )
            assert m, (short, nodes)
            uids[short] = int(m[1])
        assert len(set(uids.values())) == 3 and all(10000 <= u <= 19999 for u in uids.values()), uids

        # A guest recreates itself: a new instance with the saved state, still under its own Application.
        # Then dark mode reaches every window, and each app hears of it in its own resources.
        assert "gen=0 own=" in nodes, nodes
        tap("beta Recreate")
        wait_for(port, "sc=false gen=1 own=true night=false", "alpha ready", "gamma ready")
        assert ctl(port, "windows").count("DecorView@") == 3, ctl(port, "windows")
        assert ctl(port, "appearance dark").startswith("ok"), "appearance dark"

        def status(short, *parts):
            deadline = time.monotonic() + 5
            while True:
                text = ctl(port, "nodes")
                line = re.search(rf'"{short} ready [^"]*"', text)
                if line and all(p in line[0] for p in parts):
                    return
                assert time.monotonic() < deadline, (short, parts, text)
                time.sleep(.02)

        for short, gen in (("alpha", 1), ("beta", 2), ("gamma", 1)):
            status(short, f"gen={gen} ", "night=true")
        assert ctl(port, "windows").count("DecorView@") == 3, ctl(port, "windows")

        # The device's own broadcast reaches receivers that are not exported; they outlive `restart`.
        for count, (network, restart) in enumerate((("airplane", True), ("online", False)), 1):
            ctl(port, f"network {network}")
            for short in ("alpha", "beta", "gamma"):
                tap(f"{short} CheckUid")
                status(short, f"air={count} ")
            if restart:
                assert ctl(port, "restart").startswith("ok"), "restart"
                wait_for(port, "alpha ready", "beta ready", "gamma ready")

        # Each goAsync() receiver adds to the result before the next one runs, and the sender sees all of them.
        tap("alpha Ordered")
        status("alpha", "ord=start+", "+alpha", "+beta", "+gamma")

        tap("alpha Aborted")
        status("alpha", "ord=by-beta")  # first by its priority, and the last

        # One of the device's that manifest receivers of new apps may have too.
        assert not ctl(port, "timezone Asia/Tokyo").startswith("error")
        for short in ("alpha", "beta", "gamma"):
            tap(f"{short} CheckUid")
            status(short, "tz=1 ")

        # One Intent object sent twice: the second start has a caller too, so neither reaches a private activity.
        log_off = log.stat().st_size
        tap("alpha SecretTwice")
        wait_log(log_off, "refusing desktop activity")
        ctl(port, "settle")
        refused = log.read_bytes()[log_off:].decode(errors="replace").count("refusing desktop activity")
        assert refused == 2 and "secret screen" not in ctl(port, "nodes"), refused

        # 2. Cross-UID checkCallingPermission + Crash Scenario 1 (Beta main-thread RuntimeException).
        tap("alpha BindBeta")
        wait_for(port, f"alpha ping=0 bind=cUid={uids['alpha']}:net=true:vib=true:cam=false died=0 disc=0")
        tap("gamma BindBeta")
        wait_for(port, f"gamma ping=0 bind=cUid={uids['gamma']}:net=true:vib=false:cam=false died=0 disc=0")
        tap("beta SchedJob")
        wait_for(port, "beta ping=0", "job=1")
        assert "201" in ctl(port, "jobs"), ctl(port, "jobs")

        tap("alpha OpenBeta")
        wait_for(port, "guestScreen=beta calling=dev.apksim.isoalpha")

        log_off = log.stat().st_size
        frames_before = int(ctl(shell, "shown 0"))
        tap("beta CrashMain")
        wait_log(log_off, "FATAL EXCEPTION", "dev.apksim.isobeta", "beta main boom")
        assert stats(port)["pid"] == pid
        wait_for(port,
                 f"alpha ping=0 bind=cUid={uids['alpha']}:net=true:vib=true:cam=false died=1 disc=1 res=cancel:71",
                 f"gamma ping=0 bind=cUid={uids['gamma']}:net=true:vib=false:cam=false died=1 disc=1")
        assert wait_for(port, "none", cmd="stack dev.apksim.isobeta") == "none"
        assert ctl(port, "windows").count("DecorView@") == 2, ctl(port, "windows")
        assert wait_for(port, "none", cmd="jobs") == "none"

        tap("alpha Ping")
        tap("gamma Ping")
        wait_for(port, "alpha ping=1", "gamma ping=1")
        assert int(ctl(shell, "shown 0")) > frames_before

        # 3. Crash Scenario 2: Relaunch Beta cleanly via NEW_TASK from Alpha.
        tap("alpha ReviveBeta")
        wait_for(port, f"beta ready uid={uids['beta']}")
        assert ctl(port, "windows").count("DecorView@") == 3, ctl(port, "windows")
        assert stats(port)["pid"] == pid

        # 4. Crash Scenario 3: Draw/traversal crash (View.onDraw) in Beta -> Trap A/B recovery.
        log_off = log.stat().st_size
        frames_before = int(ctl(shell, "shown 0"))
        tap("beta CrashDraw")
        wait_log(log_off, "FATAL EXCEPTION", "dev.apksim.isobeta", "beta draw boom")
        assert wait_for(port, "none", cmd="stack dev.apksim.isobeta") == "none"
        assert ctl(port, "windows").count("DecorView@") == 2, ctl(port, "windows")
        assert stats(port)["pid"] == pid
        tap("alpha Ping")
        tap("gamma Ping")
        wait_for(port, "alpha ping=2", "gamma ping=2")
        assert int(ctl(shell, "shown 0")) > frames_before

        # 5. Crash Scenario 4: Background thread crash in Gamma -> contained to Gamma, Alpha survives.
        log_off = log.stat().st_size
        frames_before = int(ctl(shell, "shown 0"))
        tap("gamma CrashBg")
        wait_log(log_off, "FATAL EXCEPTION", "dev.apksim.isogamma", "gamma bg boom")
        assert wait_for(port, "none", cmd="stack dev.apksim.isogamma") == "none"
        assert ctl(port, "windows").count("DecorView@") == 1, ctl(port, "windows")
        assert stats(port)["pid"] == pid
        tap("alpha Ping")
        wait_for(port, "alpha ping=3")
        assert int(ctl(shell, "shown 0")) > frames_before

        # 6. The top frame is a class all three bring: the crash is the one app's that the stack names alone.
        tap("alpha ReviveBeta")
        wait_for(port, f"beta ready uid={uids['beta']}")
        log_off = log.stat().st_size
        tap("beta CrashShared")
        wait_log(log_off, "FATAL EXCEPTION", "dev.apksim.isobeta", "beta shared boom")
        assert wait_for(port, "none", cmd="stack dev.apksim.isobeta") == "none"
        tap("alpha Ping")
        wait_for(port, "alpha ping=4")
        # No frame of one app's alone: the one in use, and never all of them.
        tap("alpha ReviveBeta")
        wait_for(port, f"beta ready uid={uids['beta']}")
        log_off = log.stat().st_size
        tap("beta CrashLibrary")
        wait_log(log_off, "FATAL EXCEPTION", "dev.apksim.isobeta", "library boom")
        assert wait_for(port, "none", cmd="stack dev.apksim.isobeta") == "none"
        tap("alpha Ping")
        wait_for(port, "alpha ping=5")
        assert stats(port)["pid"] == pid

        time.sleep(2)
        idle = private_mb(pid)
        assert idle > 0
        print(f"Isolation & crash containment JVM {pid}, idle {idle:.1f} MiB, "
              f"distinct UIDs {uids}", flush=True)


def arbitrary_apps(folder, compose):
    def fixture(name):
        return ROOT / "testapks" / f"{name}-fixture" / f"{name}-fixture.apk"

    focus, keyboard = fixture("focus"), fixture("keyboard")
    workspace = folder / "custom workspace"
    for sources, reason in (([focus], "2 through 6"), ([focus] * 7, "2 through 6"),
                            ([focus, keyboard, focus], "duplicate package"),
                            ([focus, Path(__file__)], "invalid APK"),
                            ([focus, ROOT / "testapks/launch-priority/launch-priority.apk"], "classes.dex"),
                            ([focus, keyboard.with_name("missing.apk")], "expected an APK file"),
                            ([focus, ROOT / "testapks/manifest-fixture/manifest-fixture-test.apk"], "MAIN/LAUNCHER")):
        try:
            prepare_apps(workspace, sources)
        except ValueError as exc:
            assert reason in str(exc), exc
        else:
            raise AssertionError(sources)
        assert not workspace.exists()
    alias = alias_apk(folder, focus)
    for sources in ([focus, compose or keyboard],
                    [focus, keyboard, fixture("reader"), alias, fixture("navbar"), fixture("picture")]):
        count = len(sources)
        workspace = folder / f"{count} apps"
        prepare_apps(workspace, sources)
        assert len(list(workspace.glob("*.apk"))) == count
        has_compose = count == 2 and compose is not None
        labels = ("cell00", "FAB clicks: 0" if has_compose else LABELS[0])
        with shell_launch(folder, workspace, "dev.apksim.focusfixture", labels) as (port, pid, shell, spid, log):
            procs = processes()
            assert [p for p in tree(procs, [spid]) if procs[p][2] == "java"] == [pid]
            cols = 2 if count == 2 else 3
            width, height = (597, 680) if count == 2 else (395, 340)
            origins = [(14 + i % cols * (width + 10), 56 if count == 2 else 52 + i // cols * 350)
                       for i in range(count)]

            def check(index):
                x, y = origins[index]
                windows = wait_for(port, f"DecorView@{x},{y} {width}x{height} focused ", cmd="windows")
                assert windows.count("{resumed}") == count and windows.count(" focused ") == 1, windows
                assert stats(port)["pid"] == pid

            check(0)
            if count == 6:
                assert ctl(port, "nodes").count('text="cell00"') == 2  # alias and primary
                wait_for(port, "Weekly goals", "Row 1")
            for index, (x, y) in enumerate(origins[1:], 1):
                assert ctl(shell, f"tap {x+65} {y+17}") == "ok"
                check(index)
            if has_compose:
                node = next(n for n in ctl(port, "nodes").split("; ") if 'desc="Add" role="View"' in n)
                l, t, r, b = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
                assert ctl(shell, f"tap {(l+r)//2} {(t+b)//2}") == "ok"
                retained = "FAB clicks: 1"
            else:
                x, y = origins[1]
                assert ctl(shell, f"tap {x+60} {y+55}") == "ok"
                assert ctl(shell, "type cedar") == "ok"
                retained = 'text="cedar"'
            wait_for(port, retained)
            check(1)
            assert ctl(shell, "home") == "ok"
            wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
            assert wait_for(port, "{stopped}", cmd="windows").count("{stopped}") == count
            assert ctl(shell, "recents") == "ok"
            wait_for(shell, "mode=recents", cmd="state")
            time.sleep(.45)
            assert ctl(shell, "tap 616 410") == "ok"
            wait_for(shell, f"Workspace:running:{port}:", cmd="state")
            check(1)
            wait_for(port, retained)
            time.sleep(3)
            size = private_mb(pid)
            assert size > 0
            times = []
            for index in [0, 1] * 6:
                x, y = origins[index]
                before = int(ctl(shell, "shown 0"))
                start = time.monotonic()
                assert ctl(shell, f"tap {x+65} {y+17}") == "ok"
                focused = f"DecorView@{x},{y} {width}x{height} focused "
                while int(ctl(shell, "shown 0")) <= before or focused not in ctl(port, "windows"):
                    if time.monotonic() - start > 3:
                        raise AssertionError("no frame on focus change")
                    time.sleep(.002)
                times.append(1000 * (time.monotonic() - start))
            if count == 6:
                # Check a bottom-row window and reset from its new position.
                assert ctl(shell, "swipe 90 419 190 300 200") == "ok"
                wait_for(port, "DecorView@114,283 395x340 focused ", cmd="windows")
                assert ctl(shell, "swipe 495 609 560 670 200") == "ok"
                wait_for(port, "DecorView@114,283 460x401 focused ", cmd="windows")
                assert ctl(shell, "tap 534 300") == "ok"
                check(3)
            wait_for(port, retained)
            print(f"{count} APKs, one JVM PID {pid}, idle {size:.1f} MiB, "
                  f"12 focus taps to frame and windows median {median(times):.2f} ms max {max(times):.2f} ms", flush=True)


def desktop(folder, *, jar=None, large=None, window=False, interactive=False, stopwatch=False, workspace=None):
    with ExitStack() as stack:
        if workspace:
            port, pid, shell, shell_pid, log = stack.enter_context(shell_launch(folder, workspace))
        else:
            shell = None
            log = folder / "0.log"
            port, pid = stack.enter_context(launch(folder, 0, jar, large, tiled=True, window=window, interactive=interactive))

        def command(c):
            # Route input through the very same pointer and key paths as the NSView.
            if shell and (c == "home" or c.startswith(("tap ", "type ", "swipe "))):
                return ctl(shell, c)
            return ctl(port, c)

        tiled = [(14 + i * 405, 56, 395, 680) for i in range(3)]
        bounds = tiled.copy()

        def check(focus):
            # Exclude Clock's transient tooltips, but count every attached activity root.
            names = (".MainActivity", ".Stopwatch" if stopwatch else "com.android.deskclock.DeskClock", ".Notes")
            expected = ["DecorView@%d,%d %dx%d " % bounds[i] +
                        ("invisible " if focus is None else "focused " if i == focus else "") +
                        name + ("{stopped}" if focus is None else "{resumed}") for i, name in enumerate(names)]
            until = time.monotonic() + 3
            while True:
                windows = command("windows")
                actual = [w for w in windows.rstrip(";").split("; ") if w.startswith("DecorView@")]
                if sorted(actual) == sorted(expected):
                    break
                if time.monotonic() > until:
                    raise AssertionError(windows)
                time.sleep(.01)
            assert stats(port)["pid"] == pid
            offset = log.stat().st_size
            command("memory moderate")
            label = "hidden" if focus is None else (
                "dev.apksim.composeapp", "dev.apksim.stopwatchfixture" if stopwatch else "com.google.android.deskclock",
                "dev.apksim.notesfixture")[focus]
            while f"[tiles] checked {label}" not in log.read_bytes()[offset:].decode(errors="replace"):
                if time.monotonic() > until:
                    raise AssertionError(f"no focus confirmation for {label}")
                time.sleep(.005)

        wait_for(port, "FAB clicks: 0", "Stopwatch", "Trip notes")
        check(0)
        if interactive:
            print(f"Three windows in PID {pid}, control port {port}. Close the window to exit.", flush=True)
            return

        def tap(x, y):
            assert command(f"tap {x} {y}") == "ok"

        def frame_count():
            return int(ctl(shell, "shown 0")) if shell else stats(port)["frames"]

        drag_frames = []

        def swipe(index, start, end, expected):
            before = frame_count()
            assert command(f"swipe {start[0]} {start[1]} {end[0]} {end[1]} 200") == "ok"
            bounds[index] = expected
            check(index)
            drag_frames.append(frame_count() - before)

        def retile(index):
            x, y, w, _ = bounds[index]
            tap(x + w - 40, y + 17)
            bounds[:] = tiled
            check(index)

        def point(label):
            # Screen coordinates from Android, also for controls which move on reflow.
            node = next(n for n in command("nodes").split("; ") if label in n)
            left, top, right, bottom = map(int, re.search(r"\[(\d+),(\d+),(\d+),(\d+)\]", node).groups())
            return (left + right) // 2, (top + bottom) // 2

        def shot(name, selected):
            path = folder / (name + ".png")
            # Window focus and layout can complete a turn before the new frame.
            x, y, width, height = bounds[selected]
            # Sample the right edge inside the overlap when Clock comes forward over Notes.
            border = [(x + 10, y + 1), (x + width - 2, y + 80), (x + width - 2, y + height - 10)]
            deadline = time.monotonic() + 3
            while True:
                command(f"shot --raw {path.relative_to(ROOT)}")
                w, h, pixel = read_png(path)
                assert (w, h) == (1233, 820)
                if all(pixel(px, py)[:3] == (114, 232, 198) for px, py in border):
                    break
                if time.monotonic() > deadline:
                    raise AssertionError((name, border, [pixel(*c) for c in border]))
            if bounds != tiled:
                return
            for i in range(3):
                assert len({pixel(x, y) for x in range(24 + 405 * i, 399 + 405 * i, 7)
                            for y in range(100, 700, 7)}) > 20, f"empty pane {i}"

        paused = 'text="Start"' if stopwatch else 'desc="Start"'
        running = 'text="Pause"' if stopwatch else 'desc="Pause"'
        if stopwatch:
            tap(616, 390)
            wait_for(port, 'text="00:00.0"', paused)
        else:
            command("tap-text Stopwatch")
            wait_for(port, "stopwatch_time_text", 'text="00"')
        check(1)
        time.sleep(6)
        idle = private_mb(pid)
        assert idle > 0
        if shell:
            procs = processes()
            assert [p for p in tree(procs, [shell_pid]) if procs[p][2] == "java"] == [pid]
            shell_idle = private_mb(shell_pid)
            assert shell_idle > 0
            print(f"Shell PID {shell_pid}, idle {shell_idle:.1f} MiB, one JVM", flush=True)
        tap(*point(paused))
        wait_for(port, running)
        tap(925, 244)
        command("type Lisbon")
        wait_for(port, 'text="Lisbon" hint="Add a task"')
        check(2)
        tap(1155, 244)
        wait_for(port, "0 of 3 completed")
        tap(920, 306)
        wait_for(port, "1 of 3 completed")
        tap(353, 680)
        wait_for(port, "FAB clicks: 1")
        tap(185, 480)
        command("type Kyoto")
        wait_for(port, 'text="Kyoto" role="EditText"', "Kyoto ·", "1 of 3 completed")
        check(0)
        # The stopwatch must advance while the other apps own the keyboard.
        def elapsed():
            nodes = command("nodes")
            if stopwatch:
                return re.search(r'text="(\d+:\d\d\.\d)"', nodes)[1]
            return re.search(r'text="([^"]+)" id="[^"]+:id/stopwatch_time_text"', nodes)[1]

        before = elapsed()
        shot("running", 0)
        time.sleep(1.1)
        assert elapsed() != before
        # Drag Notes over the stopwatch, and grow it horizontally while shrinking vertically.
        # Verify the Add button really laid out again and input reaches the overlapping area.
        old_add = point('text="Add" role="Button"')
        swipe(2, (950, 73), (740, 83), (614, 66, 395, 680))
        swipe(2, (994, 731), (1094, 551), (614, 66, 495, 500))
        assert point('text="Add" role="Button"') == (old_add[0] - 110, old_add[1] + 10)
        shot("overlap", 2)
        tap(710, 254)
        command("type Maps")
        wait_for(port, 'text="Maps" hint="Add a task"', 'text="Kyoto" role="EditText"', "Lisbon")
        check(2)
        assert command("home") == "ok"
        check(None)
        if shell:
            wait_for(shell, "mode=home", "Workspace:background:", cmd="state")
            wait_for(shell, "feed=0 recent=1", cmd="presentation 0")
            assert ctl(shell, "recents") == "ok"
            wait_for(shell, "mode=recents", cmd="state")
            time.sleep(.45)
            check(None)
            shown = int(ctl(shell, "shown 0"))
            tap(616, 410)  # the actual card
            wait_for(shell, f"mode=app front=Workspace apps=Workspace:running:{port}:", cmd="state")
            wait_for(shell, "feed=1 recent=1 visible=1 active=0 frame=1", cmd="presentation 0")
            # The retained Recents frame is already on the layer before Resume draws.
            deadline = time.monotonic() + 3
            while int(ctl(shell, "shown 0")) <= shown:
                if time.monotonic() >= deadline:
                    raise AssertionError("no new shell frame after resuming from Recents")
                time.sleep(.005)
        else:
            assert command("resume") == "ok"
        wait_for(port, "1 of 3 completed", 'text="Maps"', 'text="Kyoto"', running)
        check(2)
        shot("restored", 2)
        # An exposed part raises Clock. Re-raise Notes with its own caption and restore the grid.
        tap(510, 73)
        check(1)
        shot("raised", 1)
        retile(2)
        tap(*point(running))
        wait_for(port, paused)
        check(1)
        shot("paused", 1)

        # Each tap both transfers focus and changes that pane's content.
        times = []
        for i in range(6):
            for index, x, y, label in ((0, 353, 680, f"FAB clicks: {i+2}"), (2, 920, 306, f"{i%2} of 3 completed")):
                frames = frame_count()
                start = time.monotonic()
                tap(x, y)
                while True:
                    current = frame_count()
                    if current > frames and label in command("nodes"):
                        break
                    if time.monotonic() - start > 3:
                        raise AssertionError(f"no update for {label}")
                    time.sleep(.001)
                times.append((time.monotonic() - start) * 1000)
                check(index)
        check(2)
        wait_for(port, "FAB clicks: 7", "1 of 3 completed", 'text="Maps"', 'text="Kyoto"', paused)
        # Minimum size, then maximum travel. The grip stays reachable at the far corner.
        swipe(1, (798, 720), (500, 220), (419, 56, 320, 360))
        swipe(1, (510, 73), (1190, 658), (899, 392, 320, 360))
        swipe(1, (990, 409), (55, 46), (14, 44, 320, 360))
        swipe(1, (318, 388), (860, 730), (14, 44, 862, 702))
        tap(1100, 762)  # uncovered desktop must not raise the bottom window
        check(1)
        retile(1)
        # Host input can be cancelled, including when the shell takes an edge gesture.
        assert command("touch down 170 73") == "ok"
        assert command("touch move 303 81") == "ok"
        bounds[0] = (147, 64, 395, 680)
        check(0)
        assert command("touch cancel 303 81") == "ok"
        bounds[:] = tiled
        check(0)
        swipe(0, (393, 720), (544, 614), (14, 56, 546, 574))
        swipe(0, (160, 73), (350, 133), (204, 116, 546, 574))
        shot("compose", 0)
        tap(*point('desc="Add" role="View"'))
        wait_for(port, "FAB clicks: 8", 'text="Kyoto"', 'text="Maps"')
        assert command("restart").startswith("ok")
        wait_for(port, "FAB clicks: 0", "0 of 2 completed", "Stopwatch")
        bounds[:] = tiled
        check(0)
        print(f"Window moves and resizes, frames observed per 200 ms gesture: {drag_frames}", flush=True)
        assert min(drag_frames) > 1, "expected live updates during each drag"
        print(f"Three windows PID {pid}, stopped stopwatch idle {idle:.1f} MiB, "
              f"12 tap-to-frame-and-nodes ms median {median(times):.2f} max {max(times):.2f}", flush=True)


def main():
    if not __debug__:
        raise RuntimeError("run without -O to check fixture state")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compose-clock", metavar=("COMPOSE_APK", "CLOCK_APK"), nargs=2, type=Path,
                        help="trusted Compose sample and SDK Clock 7.1 instead of the small fixtures")
    parser.add_argument("--compare-switch", action="store_true",
                        help="compare driver and queued Resume within the shared JVM configuration")
    parser.add_argument("--compose", type=Path, help="use the local stopwatch with this Compose sample")
    parser.add_argument("--stacks", action="store_true", help="check independent stacks in the background Mac shell")
    parser.add_argument("--cross-app", action="store_true", help="check cross-app launches in the background Mac shell")
    parser.add_argument("--ipc", action="store_true", help="check in-JVM services, Binder IPC, providers, broadcasts, and jobs")
    parser.add_argument("--tasks", action="store_true", help="check multiple tasks per package and per-task shell Recents")
    parser.add_argument("--isolation", action="store_true", help="check virtual UIDs and per-app Java crash containment")
    parser.add_argument("--apps", action="store_true", help="check custom two- and six-APK groups in the background shell")
    parser.add_argument("--shell", action="store_true", help="test the shared desktop via the background Mac OS shell")
    parser.add_argument("--tiles", action="store_true", help="run Compose, Clock and a local notes APK side by side")
    parser.add_argument("--window", action="store_true", help="test tiles in a background Mac window")
    parser.add_argument("--interactive", action="store_true", help="leave the tiled window open for manual use")
    args = parser.parse_args()
    for standalone in ("stacks", "cross_app", "ipc", "tasks", "isolation"):
        if getattr(args, standalone) and any(v for k, v in vars(args).items() if k != standalone):
            parser.error(f"use --{standalone.replace('_', '-')} alone")
    if args.apps and (args.shell or args.tiles or args.compose_clock or args.compare_switch):
        parser.error("--apps takes only an optional --compose APK")
    if args.shell and args.tiles:
        parser.error("choose --shell or --tiles")
    if args.shell or args.tiles:
        if bool(args.compose_clock) == bool(args.compose) or args.compare_switch:
            parser.error("choose --compose-clock or --compose without --compare-switch")
    elif args.compose and not args.apps:
        parser.error("--compose requires --apps, --tiles or --shell")
    if (args.window or args.interactive) and not args.tiles:
        parser.error("--window and --interactive require --tiles")
    large = [p.resolve(strict=True) for p in args.compose_clock] if args.compose_clock else None
    pressure()
    with TemporaryDirectory(dir=ROOT / "work") as temp:
        folder = Path(temp)
        for f in (ROOT / "work").glob("app.aot*"):
            if f.is_file():
                subprocess.run(["/bin/cp", "-cp", f, folder], check=True)
        if args.stacks:
            activity_stacks(folder)
            return
        if args.cross_app:
            cross_app(folder)
            return
        if args.ipc:
            ipc_check(folder)
            return
        if args.tasks:
            tasks_check(folder)
            return
        if args.isolation:
            isolation_check(folder)
            return
        if args.apps:
            arbitrary_apps(folder, args.compose)
            return
        if args.shell:
            workspace = folder / "trusted desktop"
            if args.compose:
                prepare(workspace, args.compose)
            else:
                prepare(workspace, *large)
            desktop(folder, workspace=workspace, stopwatch=bool(args.compose))
            return
        if args.compose:
            large = [args.compose.resolve(strict=True), folder / "stopwatch.apk"]
        if not large:
            fixtures(folder)
        jar = plugin(folder, args.tiles, bool(args.compose))
        if args.tiles:
            desktop(folder, jar=jar, large=large, window=args.window or args.interactive,
                    interactive=args.interactive, stopwatch=bool(args.compose))
            return
        modes = ("driver", "shared") if args.compare_switch else ("shared", "separate")
        samples = {name: [] for name in modes}
        for name in modes + modes[::-1]:
            samples[name].append(run(folder, None if name == "separate" else jar, large, direct=name != "driver"))
        for name, runs in samples.items():
            times = [t for _, batch in runs for t in batch]
            print(f"{name} idle mean {mean(size for size, _ in runs):.1f} MiB, "
                  f"{len(times)} switches ms median {median(times):.2f} max {max(times):.2f}")


if __name__ == "__main__":
    main()
