#!/usr/bin/env python3
"""Checks what a maestro run leaves of the launcher's translated classes (cache/classes), without Maestro, adb or apksim:
a stand-in launcher writes translated packs the way ClassCache does, to APKSIM_MAESTRO_CLASSES when the run gives one and
otherwise to its own cache/classes (where the old symlink sent them). The launcher's cache/classes (the seed) must not
change; the APK's own folder keeps its packs between runs; another APK's folder holds none of them; a link in the APK's folder
(to another APK's) is never followed. The sandbox's side
(the folder written, the seed refused) is checked by scripts/check-sandbox-writes.sh on a Mac.
`python3 scripts/maestro-classes-check.py [OTHER/maestro.py]`, about a second."""
import asyncio
import hashlib
import importlib.util
import os
from pathlib import Path
import shutil
import sys
import tempfile
import time
import types

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("maestro", sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "maestro.py"))
maestro = importlib.util.module_from_spec(spec)
spec.loader.exec_module(maestro)

PKG = "com.example.app"
bad = 0


def check(ok, what):
    global bad
    print(("ok   " if ok else "FAIL ") + what)
    bad += 0 if ok else 1


def snapshot(folder):
    """Every file under folder with its content hash, or {} when the folder is missing; a symlink is listed as a link."""
    out = {}
    if not folder.exists() and not folder.is_symlink():
        return out
    for path in sorted(folder.rglob("*")) if folder.is_dir() else []:
        rel = str(path.relative_to(folder))
        out[rel] = "link" if path.is_symlink() else hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else "dir"
    return out


# The stand-in launcher: records the environment it was given, then writes a pack of the APK (its last argument).
STANDIN = '''#!/bin/sh
for a; do apk="$a"; done
echo "$APKSIM_MAESTRO_CLASSES $APKSIM_MAESTRO_SEED" >> "{log}"
if [ -n "$APKSIM_MAESTRO_CLASSES" ]; then out="$APKSIM_MAESTRO_CLASSES"; else out="$APKSIM_HOME/cache/classes"; fi
mkdir -p "$out/rt2" && cat "$apk" > "$out/rt2/App.pack"
mkdir -p "$APKSIM_HOME/tmp/$$"; echo 1 > "$APKSIM_HOME/tmp/$$/adb.port"
while :; do sleep .05; done
'''


async def start(tmp, apk, startup, name):
    """One maestro run's worker, started as run() starts it, with the launcher as the stand-in."""
    home = tmp / name
    home.mkdir()
    async def adb(*args):
        return PKG if "getprop" in args else "Success"
    maestro.adb = adb
    maestro.ROOT = tmp
    classes = maestro.classes_for(apk, startup)
    device = maestro.Device(apk, home, classes)
    await device._start(None, True)
    device.proc.kill()
    await device.proc.wait()
    return device, classes


HELD = []  # shared locks taken by this check, as a run takes them


def extra(tmp, apk1):
    """The cases beside the wiring: a split APK, a state folder that cannot be written, and the 14-day pruning."""
    startup = tmp / "work"
    split = tmp / "split.apks"
    split.mkdir()
    check(maestro.classes_for(split, startup) is None, "a folder of split APKs gets no kept classes, and no error")
    ro = tmp / "readonly"
    (ro / "cache").mkdir(parents=True)
    (ro / "cache" / "maestro-classes").write_text("not a folder")  # mkdir fails for any user, root included
    check(maestro.classes_for(apk1, ro) is None, "a state folder that cannot be written gets no kept classes, and no error")
    if hasattr(os, "geteuid") and os.geteuid() != 0:  # root writes anywhere, so the mode is no test for it
        locked = tmp / "chmod-readonly"
        (locked / "cache").mkdir(parents=True)
        (locked / "cache").chmod(0o555)
        try:
            check(maestro.classes_for(apk1, locked) is None, "a read-only state folder (mode 555) gets no kept classes, and no error")
        finally:
            (locked / "cache").chmod(0o755)
    root = startup / "cache" / "maestro-classes"
    old, fresh, other, outside = "c" * 64, "e" * 64, "keep-me", "d" * 64
    for name in (old, fresh, other):
        (root / name / "classes").mkdir(parents=True, exist_ok=True)
    target = tmp / "outside-folder"
    target.mkdir()
    (target / "file").write_text("untouched")
    (root / outside).symlink_to(target)
    day = 86400
    for name in (old, other, outside):
        t = time.time() - 20 * day
        os.utime(root / name, (t, t), follow_symlinks=False)
    os.utime(root / fresh, None)
    apk_new = tmp / "three.apk"
    apk_new.write_bytes(b"third app")
    maestro.classes_for(apk_new, startup)
    check(not (root / old).exists(), "a folder of an APK not run for 14 days is removed at the next run")
    check((root / fresh).is_dir(), "a folder run within 14 days stays")
    check((root / other).is_dir(), "a folder that is not named by a SHA-256 is not removed")
    check((root / outside).is_symlink() and (target / "file").read_text() == "untouched",
          "a link in the maestro-classes folder is not followed, and its target is untouched")
    check((root / hashlib.sha256(b"third app").hexdigest() / "classes").is_dir(), "the run's own folder is made")
    # Retention by size, past the cap: the least recently run go first, but a folder a run holds (its lock taken shared) is
    # kept at any age, and the run's own folder is kept.
    import fcntl
    big = tmp / "size" / "cache" / "maestro-classes"
    now = time.time()
    folders = {"1" * 64: (20 * day, True), "2" * 64: (day, False), "3" * 64: (3600, False), "4" * 64: (60, False)}
    for name, (age, held) in folders.items():
        (big / name).mkdir(parents=True)
        (big / name / "pack").write_bytes(b"x" * 1000)
        (big / name / "run.lock").write_bytes(b"")
        os.utime(big / name, (now - age, now - age))
        if held:
            fd = os.open(big / name / "run.lock", os.O_RDONLY)
            fcntl.flock(fd, fcntl.LOCK_SH)
            HELD.append(fd)
    maestro.prune_kept(big, "4" * 64, 2500)
    left = sorted(p.name for p in big.iterdir())
    check(left == sorted(["1" * 64, "4" * 64]), "past the size cap, the least recently run go first and a folder in use stays "
                                                  f"(left: {[n[:1] for n in left]})")


def race(tmp):
    """A run's start racing another run's prune. The prune selects an APK's folder that no run holds (it has no run.lock
    yet) and pauses before removing it; a run of that APK starts meanwhile. The start must wait for the prune, and the
    folder it returns must survive with its lock held (the lock's file is not removed under it)."""
    import threading
    state = tmp / "race" / "work"
    root = state / "cache" / "maestro-classes"
    apk_a, apk_b = tmp / "race-a.apk", tmp / "race-b.apk"
    apk_a.write_bytes(b"race app a")
    apk_b.write_bytes(b"race app b")
    folder_a = root / hashlib.sha256(b"race app a").hexdigest()
    (folder_a / "classes" / "rt2").mkdir(parents=True)
    (folder_a / "classes" / "rt2" / "App.pack").write_bytes(b"a")
    old = time.time() - 20 * 86400
    os.utime(folder_a, (old, old))  # last run 20 days ago: the prune of B selects it
    selected, release = threading.Event(), threading.Event()
    real = maestro.shutil

    def paused_rmtree(path, ignore_errors=False):
        if Path(path) == folder_a:  # the prune has selected A's folder: pause before removing it
            selected.set()
            release.wait(5)
        real.rmtree(path, ignore_errors=ignore_errors)

    out = {}
    maestro.shutil = types.SimpleNamespace(rmtree=paused_rmtree, which=real.which)
    try:
        b = threading.Thread(target=lambda: out.__setitem__("b", maestro.classes_for(apk_b, state)))
        b.start()
        check(selected.wait(5), "the prune of another run selects the 20-day-old folder (race set up)")
        a = threading.Thread(target=lambda: out.__setitem__("a", maestro.classes_for(apk_a, state)))
        a.start()
        a.join(1)  # a start that is not waiting for the prune has returned by now
        release.set()
        b.join(10)
        a.join(10)
    finally:
        maestro.shutil = real
        release.set()
    check(out.get("b") is not None, "the pruning run gets its own classes folder")
    got = out.get("a")
    check(got is not None, "a run started during another run's prune gets its classes folder")
    if got is not None:
        writable_a = got[0]
        check(writable_a.is_dir(), "the folder a run holds is not removed under it")
        check((writable_a.parent / maestro.RUN_LOCK).is_file(),
              "the lock file of a run is not removed under it (the run holds it, so the prune skips the folder)")


async def run(tmp):
    startup = tmp / "work"
    seed = startup / "cache" / "classes"
    (seed / "rt1").mkdir(parents=True)
    (seed / "rt1" / "Shared.pack").write_bytes(b"the launcher's own pack")
    (seed / "rt1" / "Shared.index").write_bytes(b"its index")
    apk1, apk2 = tmp / "one.apk", tmp / "two.apk"
    apk1.write_bytes(b"first app")
    apk2.write_bytes(b"second app")
    log = tmp / "log"
    (tmp / "apksim").write_text(STANDIN.format(log=log))
    (tmp / "apksim").chmod(0o755)
    seed_before = snapshot(seed)
    os.environ["APKSIM_MAESTRO_SEED"] = "/not/the/seed"  # inherited by the caller: a run must not pass it on
    try:
        d1, (w1, s1) = await start(tmp, apk1, startup, "home1")
        check(snapshot(seed) == seed_before, "a maestro run leaves the launcher's cache/classes unchanged")
        check(not (startup / "app.aot").exists() and w1.is_dir(),
              "the run keeps its classes with no app.aot in the state folder (an AOT cache only adds the startup cache)")
        check((w1 / "rt2" / "App.pack").read_bytes() == b"first app", "the run's packs go to its own folder")
        check(not (tmp / "home1" / "cache" / "classes").is_symlink(), "the run's home holds no link to the launcher's classes")
        check(log.read_text().splitlines()[-1] == f"{w1} {s1}", "the launcher is told the own folder and the seed, not the inherited seed")
        check(s1 == seed.resolve() and w1.parent.parent.name == "maestro-classes", "the folders have the shape the launcher checks")
        check(w1 != startup / "cache" / "classes" and seed.resolve() not in w1.parents, "the own folder is not in the launcher's cache/classes")

        _, (w1b, _) = await start(tmp, apk1, startup, "home2")
        check(w1b == w1, "a second flow of the same APK gets the same folder")
        check((w1b / "rt2" / "App.pack").read_bytes() == b"first app", "that folder's packs are kept for the next flow")

        w1_before = snapshot(w1)
        _, (w2, _) = await start(tmp, apk2, startup, "home3")
        check(w2 != w1 and w2.parent.name != w1.parent.name, "another APK gets its own folder")
        check(snapshot(w1) == w1_before, "another APK's run leaves the first APK's folder unchanged")
        check((w2 / "rt2" / "App.pack").read_bytes() == b"second app", "another APK's folder holds only its own packs")

        # The app under test replaces the first APK's folder with a link to the second APK's: no run follows it.
        shutil.rmtree(w1)
        w1.symlink_to(w2)
        w2_before = snapshot(w2)
        _, classes_linked = await start(tmp, apk1, startup, "home4")
        log_last = log.read_text().splitlines()[-1]
        check(classes_linked is None, "a run whose APK folder is a link gets no classes folder")
        check(log_last == " ", "the launcher is given no classes folder and no seed for it")
        check(snapshot(w2) == w2_before, "a link to another APK's folder is not followed")
        check((tmp / "home4" / "cache" / "classes" / "rt2" / "App.pack").read_bytes() == b"first app",
              "a run with a linked folder translates into its own home")
        check(snapshot(seed) == seed_before, "the launcher's cache/classes is still unchanged")
        extra(tmp, apk1)
    finally:
        os.environ.pop("APKSIM_MAESTRO_SEED", None)


def main():
    tmp = Path(tempfile.mkdtemp(prefix="apksim-maestro-classes-")).resolve()
    try:
        asyncio.run(run(tmp))
        race(tmp)
    except Exception as e:  # e.g. an older maestro.py without classes_for: a failure, said as one
        check(False, f"the maestro run failed: {e!r}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("maestro-classes-check: " + ("FAILED" if bad else "all passed"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
