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
CP = "work/apksim.jar:work/runtime/lib/*"
OPTIONS = '-Dapksim.cacheRootExtra=keep -Dnote="an unrelated option"'


# Use the real selector, including the locale lookup, the restart hand-off and the slot's device.
# No --fresh or app code runs in this JVM. Reject a shared selection before taking its lock.
PROBE = """
package dev.apksim;
import java.nio.file.*;
class TrainingSlot {
  public static void main(String[] args) throws Exception {
    Path root = Path.of(System.getProperty("apksim.cacheRoot"));
    Path state = Path.of(System.getenv("APKSIM_HOME"));
    String pkg = System.getProperty("apksim.package");
    if (args[0].equals("refuse")) {
      try {
        Storage.peekDataDir(root, pkg);
        throw new AssertionError("peek accepted invalid training directory");
      } catch (java.io.IOException expected) {}
      try {
        Storage.dataDir(root, pkg);
        throw new AssertionError("allocation accepted invalid training directory");
      } catch (java.io.IOException expected) {}
      try {
        SimTestStorage.root();
        throw new AssertionError("test reports accepted invalid training directory");
      } catch (java.io.IOException expected) {}
      return;
    }
    Path slot = Storage.peekDataDir(root, pkg);
    if (args[0].equals("ordinary")) {
      if (!slot.equals(root.resolve("data").resolve(pkg).resolve("apkaot-0"))) throw new AssertionError();
    } else {
      if (!slot.startsWith(state.resolve("tmp")) || !root.equals(state.resolve("cache"))) throw new AssertionError();
      if (!ReplacedClasses.known().contains("sample/Patched")) throw new AssertionError();
      if (!ClassCache.open(new String[0], pkg).hints().contains(args[1])) throw new AssertionError();
      if (!"an unrelated option".equals(System.getProperty("note"))) throw new AssertionError();
    }
    if (args[0].equals("ordinary") || args[0].equals("pair")) {
      // A recording can write a report both in the test and in a listener after teardown.
      // Neither the default destination nor an inherited testOutputs may receive it.
      boolean pair = args[0].equals("pair");
      Path outputs = state.resolve("reports");
      if (!pair) System.setProperty("apksim.testOutputs", outputs.toString());
      if (!outputs.toString().equals(System.getProperty("apksim.testOutputs"))) throw new AssertionError();
      Path reports = (pair ? slot.getParent() : root).resolve("test-outputs/googletest");
      if (!SimTestStorage.root().equals(pair ? reports : outputs.resolve("googletest"))) throw new AssertionError();
      System.clearProperty("apksim.testOutputs");
      if (!SimTestStorage.root().equals(reports)) throw new AssertionError();
    }
    if (!Storage.dataDir(root, pkg).equals(slot)) throw new AssertionError();
    Path device = SlotDevice.dirFor(slot);
    if (Restarts.restarted()) {
      if (!Files.readString(device.resolve("saved")).equals("device")) throw new AssertionError();
    } else {
      Files.createDirectory(device);
      Files.writeString(device.resolve("saved"), "device");
    }
    System.out.println(slot);
  }
}
"""


def probe(state, cache, name, mode):
    cmd = [os.environ["JVM"], "-XX:TieredStopAtLevel=1", "-Dapksim.cacheRoot=" + str(cache),
           "-Dapksim.dataSlots=" + name, "-Dapksim.package=" + PKG, "-Dapksim.apk=" + os.environ["FIXTURE"]]
    if mode == "restart":
        cmd.append("-Dapksim.restart=slot=apkaot-0")
    result = subprocess.run([*cmd, "-cp", f"{state.parent}:{CP}", "dev.apksim.TrainingSlot", mode, CLASS],
                            env=dict(os.environ, APKSIM_HOME=str(state)), capture_output=True, timeout=20)
    # HotSpot echoes environment options on stderr. Never include them in test output.
    if result.returncode:
        (state / "probe-failed").write_text(mode)
        raise AssertionError(mode)
    return Path(result.stdout.decode().strip())


def train(state, key):
    # Pause before exec so even an old PID-named scratch directory is in place before training starts.
    root = state.parent
    cds = state / "cache/cds"
    apk = os.environ["FIXTURE"]
    args = [os.environ["JVM"], "-XX:TieredStopAtLevel=1", "-XX:+UseSerialGC", "-Xmx1g",
            "-Dapksim.cacheRoot=" + str(state / "cache"), "-cp", CP,
            "dev.apksim.ApkAot", apk, cds, key, root, state, "stat", "cp"]
    if key == "pair":
        lists = state / "cache/test-classes/pair"
        lists.mkdir(parents=True)
        (lists / "one").write_text("10 Test#method\n" + CLASS + "\n")
        args.append(apk)
    # Training must force a cold child even when its caller (including a nested run) opts into standbys.
    env = dict(os.environ, KEY=key, _JAVA_OPTIONS=OPTIONS, APKSIM_STANDBY="1")
    if key == "pair":
        env["_JAVA_OPTIONS"] += f' -Dapksim.testOutputs="{state / "reports"}"'
    if key == "interrupt":
        # HotSpot applies this after even an explicit --jvm cacheRoot. It must not select saved slots.
        env["_JAVA_OPTIONS"] += f' -Dapksim.cacheRoot="{state / "cache"}"'
    with subprocess.Popen(["/bin/sh", "-c", 'read ready && exec "$@"', "start", *args],
                          stdin=subprocess.PIPE, stderr=subprocess.PIPE, env=env) as p:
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
            if (state / "probe-failed").exists():
                raise AssertionError("storage probe failed during " + (state / "probe-failed").read_text())
            assert p.returncode == 0, key
            if key == "linked":
                assert b"training scratch" in err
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
        assert (cds / "linked.failed").read_text() == "stat\nfailed\n"
    elif key in ("timeout", "interrupt"):
        reason = "timeout" if key == "timeout" else "failed"
        assert (cds / (key + ".failed")).read_text() == f"stat\n{reason}\n"
        assert not (cds / (key + ".stamp")).exists()
    else:
        stamp = cds / (key + ".stamp")
        assert stamp.is_file() and stamp.read_text() == f"{root}\nstat\ncp\n" + ("pair\n" if key == "pair" else ""), key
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
        assert os.environ["APKSIM_NOCACHE"] == "1" and "APKSIM_APK_AOT_SLOTS" not in os.environ
        assert Path(props["-XX:AOTConfiguration"]).read_text() == "record"
        Path(props["-XX:AOTCache"]).write_text("cache")
        return
    assert "--no-autofill" in args and "APKSIM_NOCACHE" not in os.environ
    cache = Path(props.get("-Dapksim.cacheRoot", state / "cache"))
    name = args[args.index("--data-slots") + 1]
    if mode == "prewarm":
        hint = cache / HINT
        hint.parent.mkdir(parents=True, exist_ok=True)
        hint.write_text(CLASS + "\n")
    slot = probe(state, cache, name, "pair" if key == "pair" else "launch")
    if mode == "prewarm":
        assert probe(state, cache, name, "restart") == slot
    stage = "boot" if "-Dapksim.aotBoot" in props else mode
    with (state / "launches").open("a") as log:
        print(key, stage, slot.resolve(), file=log)
    (slot / "link").symlink_to(state / "cache/data")
    if key == "timeout":
        sys.exit(124)
    if key == "interrupt":
        signal.raise_signal(signal.SIGTERM)  # Only this stand-in.
    if mode == "prewarm":
        assert "--fresh" in args and os.environ["APKSIM_APK_AOT"] == "0"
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
    recorded = Path("work/jdk.path")
    jdk = (recorded.read_text().strip() if recorded.exists() else
           subprocess.check_output(["bash", "-c", 'ROOT=$PWD; source scripts/jdk.sh && printf %s "$JDK"'], text=True))
    os.environ["JVM"] = str(Path(jdk).absolute() / "bin/java")
    debug = Path("testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk")
    os.environ["FIXTURE"] = str((debug if debug.exists() else Path("work/testapp.apk")).absolute())
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        for name in ("_JAVA_OPTIONS", "JDK_JAVA_OPTIONS", "JAVA_TOOL_OPTIONS", "APKSIM_APK_AOT_SLOTS"):
            os.environ.pop(name, None)
        os.environ.update(HOME=tmp, TMPDIR=tmp)
        source = root / "TrainingSlot.java"
        source.write_text(PROBE)
        javac = Path(os.environ["JVM"]).with_name("javac")
        subprocess.run([javac, "-cp", CP, "-d", root, source], check=True, timeout=30)
        ordinary = root / "ordinary"
        ordinary.mkdir()
        probe(ordinary, ordinary / "cache", "apkaot", "ordinary")
        # Even a malformed, missing or linked stage must not fall back to that ordinary slot.
        build = ordinary / "tmp/apkaot-1"
        build.mkdir(parents=True)
        (build / "slots-1").symlink_to(ordinary / "cache/data" / PKG)
        os.environ["APKSIM_STANDBY"] = "0"
        for bad in ("../cache/data", "apkaot-1/slots-2", "apkaot-1/slots-1"):
            os.environ["APKSIM_APK_AOT_SLOTS"] = bad
            probe(ordinary, ordinary / "cache", "apkaot", "refuse")
        # With an otherwise valid directory, only a cold launch in the training namespace is allowed.
        (build / "slots-3").mkdir()
        os.environ["APKSIM_APK_AOT_SLOTS"] = "apkaot-1/slots-3"
        probe(ordinary, ordinary / "cache", "other", "refuse")
        os.environ["APKSIM_STANDBY"] = "1"
        probe(ordinary, ordinary / "cache", "apkaot", "refuse")
        # The builder must replace the inherited stage on each launch and drop it at create.
        (root / "apksim").symlink_to(Path(__file__).resolve())
        state = root / "training state"
        apk = Path(os.environ["FIXTURE"]).stat()
        marker = state / "cache/replaced" / f"{apk.st_ino}_{apk.st_size}_{int(apk.st_mtime)}"
        marker.parent.mkdir(parents=True)
        marker.write_text("sample/Patched\n")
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
        assert marker.read_text() == "sample/Patched\n"
        assert len(list((state / "tmp").iterdir())) == 4  # Only the pre-existing folders.
        linked = root / "linked"
        linked.mkdir()
        (linked / "tmp").symlink_to(state / "tmp")
        train(linked, "linked")
        assert not (linked / "lost").exists()
        print("ok   APK training slots, restarts, hints, hot fixes, concurrent pair, test reports, fallback and failures")


if __name__ == "__main__":
    launch() if Path(sys.argv[0]).name == "apksim" else check()
