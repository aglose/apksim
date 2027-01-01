#!/usr/bin/env python3
"""Checks instrument.py's test-impact selection and balanced shards on the test app (docs/affected-tests.md).

Usage: affected-check.py [--image IMAGE] [--broken DIR] [--keep]
       affected-check.py --build-broken DIR

1. Records the test app's androidTest suite (--record-deps) with JUnit XML for timings.
2. Beside that, breaks the source files of the cases below (changes that compile and that some test notices), builds the
   two APKs once with Gradle and puts the files back, whatever happens. The whole suite runs on the broken build (in
   shards balanced by the times just recorded: every test exactly once), then for each file only the tests --affected-by
   selects for it. Which file a failure is due to is known from the test's class: every test a file breaks must be among
   those selected for that file alone, the selected run must fail exactly as the whole one did, and the selection must
   leave tests out.
3. Without running anything: the app module's resources, manifest and build file and the root project's files select
   the whole suite; a source or build file of a module outside the APKs and an ignored path select nothing; a test
   the recording has no record of is always selected.

--build-broken only builds the broken APKs, into DIR (CI does it on a runner of its own, beside `build`); --broken takes
them from there in place of building them.
--image runs apksim in that Linux image (as CI does: `--apksim "docker run ..."`), else ./apksim. Work goes to
work/affected-check (APKs, deps file, XML); --keep leaves it there.
"""
import argparse, collections, os, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/..")
sys.path.insert(0, ROOT + "/scripts")
import affected  # noqa: E402

PROJECT = ROOT + "/testapks/composeapp"
SRC = "testapks/composeapp/app/src"
OUT = PROJECT + "/app/build/outputs/apk"
PKG = "dev.apksim.composeapp"
# (file, text in it, what to put instead, the test classes that notice it; None: every other): each makes some tests fail
# and compiles.
CASES = [
    (f"{SRC}/main/kotlin/dev/apksim/composeapp/NullBindingService.kt", 'events.add("bind")', 'events.add("bound")',
     {f"{PKG}.NullBindingTest", f"{PKG}.BindServiceTest"}),
    (f"{SRC}/main/kotlin/dev/apksim/composeapp/MainActivity.kt", "onClick = { count++ }", "onClick = { count += 2 }", None),
    (f"{SRC}/androidTest/java/dev/apksim/composeapp/SyncCache.java", "return minVersion % 2;", "return minVersion % 2 + 1;",
     {f"{PKG}.TranslatorTest"}),
]


def cases(xml):
    """{(class, method): failed?} from a JUnit XML file, in which no test may be twice."""
    found = [((c.get("classname"), c.get("name")), c.find("failure") is not None) for c in ET.parse(xml).iter("testcase")]
    twice = sorted(t for t, n in collections.Counter(t for t, _ in found).items() if n > 1)
    if twice:
        sys.exit(f"  FAIL  {len(twice)} tests ran more than once ({os.path.basename(xml)}): {twice[:5]}")
    return dict(found)


def build_broken(into):
    """The two APKs with the files of CASES broken, in [into]; the sources are put back."""
    originals = {}
    try:
        for path, old, new, _ in CASES:
            full = ROOT + "/" + path
            text = open(full).read()
            if text.count(old) != 1:
                sys.exit(f"{path}: '{old}' is not in it exactly once (the test app changed: update CASES)")
            originals[full] = text
            with open(full, "w") as f:
                f.write(text.replace(old, new))
        subprocess.run(["./gradlew", "-q", ":app:assembleDebug", ":app:assembleDebugAndroidTest"], cwd=PROJECT, check=True)
        os.makedirs(into, exist_ok=True)
        shutil.copy(OUT + "/debug/app-debug.apk", into + "/app.apk")
        shutil.copy(OUT + "/androidTest/debug/app-debug-androidTest.apk", into + "/test.apk")
    finally:
        for full, text in originals.items():
            with open(full, "w") as f:
                f.write(text)


def instrument(work, apks, *args):
    """instrument.py from [work] (the folder an image mounts), on [apks] (a folder under it); returns its exit code
    and stderr."""
    cmd = [sys.executable, ROOT + "/scripts/instrument.py"]
    if IMAGE:
        cmd += ["--apksim", f"docker run --rm -v {work}:/work {IMAGE}"]
    cmd += [f"{apks}/app.apk", f"{apks}/test.apk", *args]
    r = subprocess.run(cmd, cwd=work, capture_output=True, text=True)
    return r.returncode, r.stderr


def main():
    global IMAGE
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("--image")
    p.add_argument("--broken", metavar="DIR")
    p.add_argument("--build-broken", metavar="DIR")
    p.add_argument("--keep", action="store_true")
    a = p.parse_args()
    if a.build_broken:
        build_broken(os.path.abspath(a.build_broken))
        return
    IMAGE = a.image
    work = ROOT + "/work/affected-check"
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    problems = []

    def check(ok, what):
        print(("  ok    " if ok else "  FAIL  ") + what, flush=True)
        if not ok:
            problems.append(what)

    began = time.time()

    def step(what):  # printed once its runs are done
        print(f"{what} ({time.time() - began:.0f} s in)", flush=True)

    shutil.copytree(OUT, work + "/base-out")
    os.makedirs(work + "/base")
    shutil.copy(work + "/base-out/debug/app-debug.apk", work + "/base/app.apk")
    shutil.copy(work + "/base-out/androidTest/debug/app-debug-androidTest.apk", work + "/base/test.apk")
    with ThreadPoolExecutor(1) as pool:
        recording = pool.submit(instrument, work, "base", "--shards", "3", "--record-deps", "deps.json.gz", "--xml", "base.xml")
        if a.broken:
            shutil.copytree(a.broken, work + "/broken")
        else:
            try:
                build_broken(work + "/broken")
            finally:
                shutil.rmtree(OUT)  # the test app's outputs as they were
                shutil.copytree(work + "/base-out", OUT)
        code, err = recording.result()
    step("recording the suite")
    check(code == 0, "the suite passes while recording")
    base = cases(work + "/base.xml")
    doc = affected.read_deps(work + "/deps.json.gz")
    # The test app's @Ignore'd tests never start, so no code of theirs runs and they have no record:
    # selection always picks them, which costs nothing (instrument.py --isolate reports them without a process).
    ignored = {("dev.apksim.composeapp.IgnoredTest", "ignoredOnItsMethod"), ("dev.apksim.composeapp.IgnoredClassTest", "null"),
               ("dev.apksim.composeapp.ClassFixtureArgumentsTest", "a_ignored"),
               ("dev.apksim.composeapp.LeftBehindIgnoredTest", "bIsIgnored")}
    check(ignored <= set(base) and not {f"{c}#{m}" for c, m in ignored} & set(doc["tests"]),
          "the @Ignore'd tests are listed and have no record")
    every = sorted(set(base) - ignored)
    check(set(doc["tests"]) >= {f"{c}#{m}" for c, m in every}, f"every one of the {len(every)} tests that run has a record")

    code, err = instrument(work, "broken", "--shards", "3", "--timings", "base.xml", "--xml", "broken.xml")
    whole = cases(work + "/broken.xml")
    step("breaking " + ", ".join(os.path.basename(path) for path, *_ in CASES))
    shards = [line.strip() for line in err.splitlines() if "shard" in line]
    check(sorted(whole) == sorted(base) and any("by measured time" in line for line in shards),
          f"in 3 shards balanced by those times, each of the {len(base)} tests runs once")
    for line in shards:
        print("        " + line)
    failed = {t for t, bad in whole.items() if bad}
    known = set().union(*(classes for *_, classes in CASES if classes))

    def selected(path):
        name = os.path.splitext(os.path.basename(path))[0]
        instrument(work, "broken", "--affected-by", "deps.json.gz", "--changed", ROOT + "/" + path, "--xml", f"{name}-sel.xml")
        return cases(f"{work}/{name}-sel.xml")
    with ThreadPoolExecutor(len(CASES)) as pool:
        chosen_by = list(pool.map(selected, [path for path, *_ in CASES]))
    step("only the tests each file affects")
    for (path, _, _, classes), chosen in zip(CASES, chosen_by):
        name = os.path.basename(path)
        broke = {t for t in failed if (t[0] in classes if classes else t[0] not in known)}
        check(bool(broke), f"{name}: the change makes {len(broke)} tests fail on the whole suite")
        check(broke <= set(chosen), f"{name}: every one of them is selected ({len(chosen)} of {len(whole)} run)"
              + ("" if broke <= set(chosen) else f"; missed {sorted(broke - set(chosen))}"))
        fails = {t for t, bad in chosen.items() if bad}
        check(fails == failed & set(chosen), f"{name}: the selected run fails as the whole one did"
              + ("" if fails == failed & set(chosen) else f"; differ {sorted(fails ^ (failed & set(chosen)))}"))
        check(len(chosen) < len(whole), f"{name}: {len(whole) - len(chosen)} unaffected tests are left out")

    step("changes the class map cannot see, and tests it has no record of")
    for path, why in [(f"{SRC}/main/res/values/strings.xml", "a resource of the app"),
                      ("testapks/composeapp/app/build.gradle.kts", "the app's build file"),
                      (f"{SRC}/main/AndroidManifest.xml", "the app's manifest"),
                      ("testapks/composeapp/settings.gradle.kts", "the root project's settings"),
                      ("testapks/composeapp/gradle/libs.versions.toml", "the version catalog")]:
        classes, note = affected.affected_classes(doc, [(path, ROOT + "/" + path)])
        check(classes is None, f"{why} runs the whole suite ({note})")
    for path, why in [("testapks/composeapp/uiserver/src/main/java/dev/apksim/uiserver/UiServer.java",
                       "a source file of another APK's module"),
                      ("testapks/composeapp/uiserver/build.gradle.kts", "that module's build file")]:
        classes, notes = affected.affected_classes(doc, [(path, ROOT + "/" + path)])
        check(classes == set(), f"{why} selects nothing ({notes})")
    classes, notes = affected.affected_classes(doc, [("docs/x.md", None), ("README.md", None)], ignore=["*.md"])
    check(classes == set(), "ignored paths select nothing")
    unrecorded = dict(doc, tests={t: v for t, v in doc["tests"].items() if not t.startswith("dev.apksim.composeapp.GlesTest#")})
    chosen, unknown = affected.select(unrecorded, every, set())
    check(chosen and all(c.endswith("GlesTest") for c, _ in chosen) and unknown == len(chosen),
          f"tests with no record (GlesTest's {unknown}) are selected even when nothing they reached changed")

    if not a.keep:
        shutil.rmtree(work, ignore_errors=True)
    if problems:
        sys.exit(f"{len(problems)} checks failed")
    print("all checks passed")


IMAGE = None
main()
