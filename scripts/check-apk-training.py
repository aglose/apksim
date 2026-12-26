#!/usr/bin/env python3
"""Run ApkAot on the test app with a stand-in launcher. No simulator or device."""
import fcntl
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile

PKG = "dev.apksim.composeapp"
CLASS = PKG.replace(".", "/") + "/ComposeApp"
HINT = Path("classes/previous") / (PKG + ".classes")


def train(state, key):
    # Pause before exec so even an old PID-named scratch directory is in place before training starts.
    root = state.parent
    cds = state / "cache/cds"
    apk = os.environ["FIXTURE"]
    args = [os.environ["JVM"], "-XX:TieredStopAtLevel=1", "-XX:+UseSerialGC", "-Xmx1g",
            "-Dapksim.cacheRoot=" + str(state / "cache"), "-cp", "work/apksim.jar:work/runtime/lib/*",
            "dev.apksim.ApkAot", apk, cds, key, root, state, "stat", "cp"]
    if key == "pair":
        lists = state / "cache/test-classes/pair"
        lists.mkdir(parents=True)
        (lists / "one").write_text("10 Test#method\n" + CLASS + "\n")
        args.append(apk)
    with subprocess.Popen(["/bin/sh", "-c", 'read ready && exec "$@"', "start", *args],
                          stdin=subprocess.PIPE, stderr=subprocess.PIPE, env=dict(os.environ, KEY=key)) as p:
        name = "apkaot" + str(p.pid % 100000)
        data = state / "cache/data" / PKG
        held = data / (name + "-1")
        old = state / "tmp" / ("apkaot-" + str(p.pid))
        slots = [name + "-0", name + "-1", name + "7-0", "apkaot-0", "default"]
        dirs = [data / (slot + suffix) for slot in slots for suffix in ("", ".device")]
        for d in [old, *dirs]:
            d.mkdir(parents=True, exist_ok=True)
            (d / "keep").write_text("original")
        link = data / (name + "-2")
        link.symlink_to(old)
        with (held / ".lock").open("w") as lock:
            fcntl.lockf(lock, fcntl.LOCK_EX)
            _, err = p.communicate(b"go\n", timeout=60)
            if key == "linked":
                assert p.returncode and b"linked training scratch folder" in err, err
            else:
                assert p.returncode == 0, err
            lost = [d.name for d in [old, *dirs] if not (d / "keep").is_file()
                    or (d / "keep").read_text() != "original"]
            if not link.is_symlink() or link.readlink() != old:
                lost.append(link.name)
            if not (held / ".lock").is_file() or not os.path.samefile(held / ".lock", lock.fileno()):
                lost.append(held.name + "/.lock")
            if lost:
                with (state / "lost").open("a") as log:
                    print(key, *lost, file=log)
    if key == "linked":
        assert not (state / "launches").exists()
    elif key in ("timeout", "interrupt"):
        reason = "timeout" if key == "timeout" else "failed"
        assert (cds / (key + ".failed")).read_text() == f"stat\n{reason}\n"
        assert not (cds / (key + ".stamp")).exists()
    else:
        stamp = cds / (key + ".stamp")
        assert stamp.is_file() and stamp.read_text() == f"{root}\nstat\ncp\n" + ("pair\n" if key == "pair" else ""), err
        assert (cds / (key + ".jar")).stat().st_size > 0
        assert (cds / (key + ".aot")).read_text() == "cache"


def launch():
    # Stand in for the launcher: --jvm options come after the default cacheRoot.
    args = sys.argv[1:]
    state = Path(os.environ["APKSIM_HOME"])
    key = os.environ["KEY"]
    props = dict(a.split("=", 1) for opt, a in zip(args, args[1:]) if opt == "--jvm" and "=" in a)
    assert "--headless" in args and "--no-network" in args and "--no-sandbox" not in args
    mode = props.get("-XX:AOTMode", "prewarm")
    if mode == "create":
        assert os.environ["APKSIM_NOCACHE"] == "1"
        assert Path(props["-XX:AOTConfiguration"]).read_text() == "record"
        Path(props["-XX:AOTCache"]).write_text("cache")
        return
    assert "--no-autofill" in args and "APKSIM_NOCACHE" not in os.environ
    cache = Path(props.get("-Dapksim.cacheRoot", state / "cache"))
    slot = cache / "data" / PKG / (args[args.index("--data-slots") + 1] + "-0")
    stage = "boot" if "-Dapksim.aotBoot" in props else mode
    with (state / "launches").open("a") as log:
        print(key, stage, slot.resolve(), file=log)
    # Never clear even a synthetic existing slot. The parent checks both selection and cleanup.
    if not slot.exists():
        slot.mkdir(parents=True)
        slot.with_suffix(".device").mkdir()
        (slot / "link").symlink_to(state / "cache/data")
    if key == "timeout":
        sys.exit(124)
    if key == "interrupt":
        signal.raise_signal(signal.SIGTERM)  # Only this stand-in.
    if mode == "prewarm":
        assert "--fresh" in args and os.environ["APKSIM_APK_AOT"] == "0"
        hint = cache / HINT
        hint.parent.mkdir(parents=True, exist_ok=True)
        hint.write_text(CLASS + "\n")
        # Complete another worker's recording while this launch still holds its slot.
        with (slot / ".lock").open("w") as lock:
            fcntl.lockf(lock, fcntl.LOCK_EX)
            train(state, "pair")
            assert os.path.samefile(slot / ".lock", lock.fileno())
        return
    assert mode == "record" and os.environ["APKSIM_APK_AOT"] == "build"
    assert Path(os.environ["APKSIM_APK_AOT_JAR"]) == state / "cache/cds" / (key + ".jar")
    if key == "pair":
        assert "--instrument" in args and args[args.index("--network-profile") + 1] == "offline"
        assert CLASS in Path(props["-Dapksim.aotLoad"]).read_text().splitlines()
        if stage != "boot":
            assert "Test#method" in args
            sys.exit(2)  # The retry records only the boot.
    else:
        assert "--fresh" in args
    Path(props["-XX:AOTConfiguration"]).write_text("record")


def check():
    jdk = Path("work/jdk.path")
    os.environ["JVM"] = str(Path(jdk.read_text().strip()).absolute() / "bin/java") if jdk.exists() else "java"
    debug = Path("testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk")
    os.environ["FIXTURE"] = str((debug if debug.exists() else Path("work/testapp.apk")).absolute())
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        os.environ.update(HOME=tmp, TMPDIR=tmp)
        (root / "apksim").symlink_to(Path(__file__).resolve())
        state = root / "training state"
        train(state, "app")
        train(state, "timeout")
        train(state, "interrupt")
        launches = [line.split(" ", 2) for line in (state / "launches").read_text().splitlines()]
        assert [(k, s) for k, s, _ in launches] == [
            ("app", "prewarm"), ("pair", "record"), ("pair", "boot"), ("app", "record"),
            ("timeout", "record"), ("interrupt", "record")]
        if (state / "lost").exists():
            raise AssertionError("removed or changed\n" + (state / "lost").read_text())
        for _, _, path in launches:
            assert (state / "tmp") in Path(path).parents and not Path(path).exists(), path
        assert len({path for _, _, path in launches}) == len(launches)
        assert (state / "cache" / HINT).read_text() == CLASS + "\n"
        assert len(list((state / "tmp").iterdir())) == 4  # Only the pre-existing folders.
        linked = root / "linked"
        linked.mkdir()
        (linked / "tmp").symlink_to(state / "tmp")
        train(linked, "linked")
        assert not (linked / "lost").exists()
        print("ok   APK training, concurrent pair and boot fallback, timeout, interruption, slots and links")


if __name__ == "__main__":
    launch() if Path(sys.argv[0]).name == "apksim" else check()
