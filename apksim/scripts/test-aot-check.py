#!/usr/bin/env python3
"""Checks the startup cache of a pair of APKs for test processes (ApkAot, TestAot; docs/internals/launch.md "Per-APK
AOT cache") against the real runtime, in a state folder of its own.

Usage: test-aot-check.py APP.apk TEST.apk [--apksim PATH]   (the test app's; a checkout or install with its startup
cache built: scripts/train.sh)

Checks, with APKSIM_TEST_AOT=3: the first processes of a pair leave a list of classes for each test class and use no
cache; one without the variable builds nothing; the next ones, two started together, start one build and do not wait
for it; a process after it maps the app's and the test APK's classes from the cache, with --jvm -Xmx too; APKSIM_APK_AOT=0, --jvm -Dapksim.deps=true and a JVM option that is not a memory one do not;
a rebuilt test APK does not, and starts from no lists; a new framework cache (app.aot) does not, and is built for from
the lists already there; after a normal launch of the app, a test process does not define the launch's classes ahead
(-Dapksim.loadAhead=true does), nor does a worker; instrument.py --workers, whose first process fills the APKs' caches
and lists the suite, leaves no list and starts no build by itself, and its processes use the cache once there is one; a
listing leaves no list, and a process that fills the caches (--prepare) starts no build either; every test passes throughout. Exits 1 on any problem.
"""
import argparse, glob, os, re, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = "dev.apksim.composeapp."
UI = PKG + "MainActivityTest#fabCountsClicks"
TESTS = [PKG + "EspressoTest#targetContextIsTheApp", PKG + "EspressoTest#screenAndArguments", UI,
         PKG + "ThermalTest#a_aListenerIsCalledAtOnceWithNone"]  # (tests of RUNS classes)
RUNS = 3
problems = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        problems.append(what)


def sources(log):
    """What a -Xlog:class+load file says: (the app's classes by source, {class: its source}, all defined from an APK)."""
    got, classes, defined = {"archive": 0, "apk": 0}, {}, 0
    for line in open(log, errors="replace"):
        defined += "source: apksim:/" in line  # (any package's)
        m = re.search(r"\] (\S+) source: (.*)", line)
        if not m or not m.group(1).startswith((PKG, "androidx.", "kotlin")):
            continue
        src = "archive" if "shared objects file" in m.group(2) else "apk" if "apksim:/" in m.group(2) else None
        if src:
            got[src] += 1
            classes[m.group(1)] = src
    return got, classes, defined


class Runs:
    def __init__(self, apksim, home, app, test):
        self.apksim, self.home, self.app, self.test, self.n = apksim, home, app, test, 0
        self.procs = []

    def start(self, name, opts=(), env=None):
        self.n += 1
        log = os.path.join(self.home, "tmp", f"classes-{self.n}.txt")
        out = open(os.path.join(self.home, f"run-{self.n}.log"), "w+")
        e = dict(os.environ, APKSIM_HOME=self.home, APKSIM_TEST_AOT=str(RUNS), APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1")
        e.pop("APKSIM_APK_AOT", None)
        e.pop("APKSIM_APK_AOT_AUTO", None)
        e.update(env or {})
        cmd = [self.apksim, "--headless", "--no-network", "--jvm", f"-Xlog:class+load:file={log}",
               "--jvm", "-Dapksim.quickExit=true", *opts,  # (as without the log, which would keep the JVM's own exit)
               "--instrument", self.test, "-e", "class", name, self.app]
        return name, log, out, subprocess.Popen(cmd, env=e, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)

    def end(self, run, what):
        """Waits for the run, whose test must pass; the sources (archive, apk) its app and test classes came from."""
        name, log, out, p = run
        p.wait(300)
        out.seek(0)
        text = out.read()
        check(p.returncode == 0 and "OK (1 test)" in text, f"{what}: {name.split('.')[-1]} passes")
        if p.returncode:
            print(text[-3000:])
        got, classes, self.defined = sources(log)
        return got, classes.get(name.split("#")[0])

    def workers(self, what, n, names, env):
        """instrument.py --workers [n] over [names], which must pass: sources() of each of its processes."""
        self.n += 1
        base = os.path.join(self.home, "tmp", f"workers-{self.n}-")
        e = dict(os.environ, APKSIM_HOME=self.home, APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1", **env)
        p = subprocess.run([sys.executable, os.path.join(HERE, "instrument.py"), self.app, self.test, "--apksim", self.apksim,
                            "--workers", str(n), "--test-timeout", "120", "-e", "class", ",".join(names), "--xml", base + "junit.xml",
                            "--", "--no-network", "--jvm", f"-Xlog:class+load:file={base}%p.txt",
                            "--jvm", "-Dapksim.quickExit=true"],
                           env=e, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=600)
        logs = glob.glob(base + "*.txt")
        check(p.returncode == 0 and len(logs) == n, f"{what}: exit {p.returncode}, {len(logs)} processes")
        if p.returncode:
            print(p.stdout[-3000:])
        return [sources(log) for log in logs]

    def fill(self, *options):
        """apksim --prepare with [options], which must end well."""
        e = dict(os.environ, APKSIM_HOME=self.home, APKSIM_TEST_AOT="1", APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1")
        p = subprocess.run([self.apksim, "--prepare", "--instrument", self.test, *options, self.app], env=e,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=300)
        check(p.returncode == 0 and "[apksim] prepare: " in p.stdout, "--prepare " + " ".join(options) + f": exit {p.returncode}")

    def run(self, what, name=UI, opts=(), env=None):
        return self.end(self.start(name, opts, env), what)


def stamps(home):
    return sorted(glob.glob(os.path.join(home, "cache", "cds", "*.stamp")))


def wait_built(home, n, seconds=240):
    end = time.time() + seconds
    while time.time() < end:
        if len(stamps(home)) >= n and not os.path.exists(os.path.join(home, "cache", "cds", "build.pid")):
            return True
        if glob.glob(os.path.join(home, "cache", "cds", "*.failed")):
            return False
        time.sleep(0.5)
    return False


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("app")
    p.add_argument("test")
    p.add_argument("--apksim", default=os.path.join(os.path.dirname(HERE), "apksim"))
    a = p.parse_args()
    state = os.environ.get("APKSIM_HOME") or os.path.join(os.path.dirname(os.path.realpath(a.apksim)), "work")
    if not os.path.exists(os.path.join(state, "app.aot")):
        sys.exit(f"no startup cache in {state}: run scripts/train.sh first")
    home = os.path.realpath(tempfile.mkdtemp(prefix="test-aot-check-"))
    os.makedirs(os.path.join(home, "tmp"))
    for f in ("app.aot", "app.aot.root", "app.aot.release"):
        if os.path.exists(os.path.join(state, f)):
            shutil.copy2(os.path.join(state, f), os.path.join(home, f))
    app, test = os.path.join(home, "app.apk"), os.path.join(home, "test.apk")
    shutil.copy2(a.app, app)
    shutil.copy2(a.test, test)
    r = Runs(os.path.abspath(a.apksim), home, app, test)
    lists = lambda: glob.glob(os.path.join(home, "cache", "test-classes", "*", "*"))
    built = lambda: stamps(home) or glob.glob(os.path.join(home, "cache", "cds", "build.*"))
    names = sorted({t.split("#")[0] for t in TESTS})
    try:
        r.workers("two workers on empty caches", 2, names, {"APKSIM_TEST_AOT": "1"})
        r.fill("-e", "log", "true")
        r.fill()
        check(not lists() and not built(), "workers, a listing and a fill leave no list and build nothing")

        for i, t in enumerate(TESTS):
            got, _ = r.run(f"process {i + 1}, no cache yet", t)
            check(got["apk"] > 0, f"process {i + 1} loads its classes from the APKs ({got})")
        check(len(lists()) == RUNS and not stamps(home), f"{len(lists())} lists of classes, one a test class, no cache built")

        r.run("APKSIM_TEST_AOT unset", env={"APKSIM_TEST_AOT": ""})
        check(not stamps(home) and not os.path.exists(os.path.join(home, "cache", "cds", "build.pid")), "APKSIM_TEST_AOT unset: no build")

        r.fill("-e", "log", "true")
        r.fill()
        check(len(lists()) == RUNS and not built(), "a process that fills the caches starts no build")

        t0 = time.time()
        two = [r.start(UI), r.start(TESTS[0])]
        for x in two:
            r.end(x, "started with the build")
        took = time.time() - t0
        check(wait_built(home, 1), f"the cache is built (the two processes that started it took {took:.1f} s)")
        log = open(os.path.join(home, "cache", "cds", "build.log")).read()
        check(len(stamps(home)) == 1 and log.count("apk-aot: built") <= 1, "by one build: " + log.strip()[-200:])

        for what, opts in (("with the cache", ()), ("with the cache and -Xmx", ("--jvm", "-Xmx900m"))):
            got, cls = r.run(what, opts=opts, env={"APKSIM_TEST_AOT": ""})  # (used without being asked to build)
            check(cls == "archive" and got["archive"] > 10 * got["apk"], f"{what}: the classes come from it ({got})")
        for got, classes, _ in r.workers("two workers with the cache", 2, names, {"APKSIM_TEST_AOT": "1"}):
            own = {c: s for c, s in classes.items() if c in names}
            check(set(own.values()) <= {"archive"} and got["archive"] > 10 * got["apk"], f"a worker's classes come from the cache ({got}, {len(own)} test classes)")
        check(len(lists()) == RUNS, "and it leaves no list")
        for what, opts, env in (("APKSIM_APK_AOT=0", (), {"APKSIM_APK_AOT": "0"}),
                                ("-Dapksim.deps=true", ("--jvm", "-Dapksim.deps=true"), None),
                                ("-XX:-UsePerfData", ("--jvm", "-XX:-UsePerfData"), None)):
            _, cls = r.run(what, opts=opts, env=env)
            check(cls == "apk", f"{what}: the cache is not used")

        os.utime(test, (time.time() + 5, time.time() + 5))  # a rebuilt test APK
        _, cls = r.run("another test APK")
        check(cls == "apk" and len(stamps(home)) == 1, "another test APK: the first pair's cache is not used")
        shutil.copystat(a.test, test)
        os.utime(os.path.join(home, "app.aot"))  # a new framework cache, as after a build and train.sh
        _, cls = r.run("another app.aot")
        check(cls == "apk", "another app.aot: the cache is not used")
        check(wait_built(home, 1), "and is built again, from the lists there")
        end = time.time() + 120
        while time.time() < end:  # (the old stamp is there until the new one replaces it)
            _, cls = r.run("after it")
            if cls == "archive":
                break
            time.sleep(2)
        check(cls == "archive", "the new cache is used")

        # What a launch of the app loaded must not be defined ahead in a test process (AppClasses.startLoadAhead).
        e = dict(os.environ, APKSIM_HOME=home, APKSIM_STANDBY="0", APKSIM_APK_AOT="0", APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1")
        subprocess.run([r.apksim, "--headless", "--no-network", "--timeout", "120", "--jvm", "-Dapksim.exitAfterSettleMs=700", app],
                       env=e, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=150)
        hints = glob.glob(os.path.join(home, "cache", "classes", "*", PKG + "classes"))
        listed = max((sum(1 for _ in open(h)) for h in hints), default=0)
        check(listed > 2000, f"a launch of the app lists the classes it loaded ({listed})")
        counts = []
        for on in ("", "true"):
            opts = ("--jvm", "-Dapksim.loadAhead=true") if on else ()
            r.run("after a launch" + (", load-ahead asked for" if on else ""), TESTS[0], opts, {"APKSIM_APK_AOT": "0"})
            counts.append(r.defined)
        check(counts[0] < listed / 2 < counts[1], f"a test process defines {counts[0]} classes, with load-ahead {counts[1]}")
        for _, _, defined in r.workers("a worker after a launch", 1, TESTS[:1], {"APKSIM_APK_AOT": "0"}):
            check(defined < listed / 2, f"a worker defines {defined}")
    finally:
        if problems:
            print(f"logs in {home}")
        else:
            shutil.rmtree(home, ignore_errors=True)
    print(f"{len(problems)} problems" if problems else "ok")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
