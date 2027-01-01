#!/usr/bin/env python3
"""Checks how a test run's process ends (Standby.leave, docs/perf-plan.md "Test processes") against the real runtime.

Usage: exit-check.py APP.apk TEST.apk [--apksim CMD]

A run must end with _exit, with its exit status kept for a passing and a failing test, and must not fall back to the
JVM's slower exit unnoticed (a libstandby without nativeLeave, one that does not load). So must a worker (--test-worker),
after its last unit's line, and a worker or a pooled process that was given no test. Runs with an option that prints
as the JVM ends (--jvm -Xlog:gc+heap+exit, or the same in JAVA_TOOL_OPTIONS) or a debugger (--debug) must end through the
JVM's exit, the first with its output; so must one that records a startup cache as ApkAot's do: the JVM lists the
classes' resolved constants in its configuration only then, and a cache made without them works, only slower. So must
one with -XX:+PerfDataSaveToFile, whose file is written then. With --apksim (the Linux image), APP and TEST are paths that
apksim sees, the runs that need the environment or a file of it are left out, and so is the check that the exit's line comes
after the tests': a container's stdout and stderr are two streams, which the engine does not keep in order. Exits 1 on any problem.
"""
import argparse, os, shlex, shutil, subprocess, sys, tempfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = "dev.apksim.composeapp."
PASSES = ["-e", "class", PKG + "FailureBundleTest#a_passes"]
FAILS = ["-e", "class", PKG + "FailureBundleTest#b_composeAssertionFails", "-e", "failOnPurpose", "true"]
RUNNER = "[apksim] %s" + PKG + "HarnessRunner%s failed: java.lang.IllegalStateException: on purpose, in the runner's %s\n"
MARK = "[apksim] leaving with "
QUICK, SLOW = MARK + "_exit", MARK + "the JVM's exit (apksim.quickExit=false)"
HEAP = "-Xlog:gc+heap+exit"


def unit(n, name):
    """The frame that gives a worker [name] as its [n]th unit (TestWorker)."""
    body = b"class\0" + name.encode() + b"\0"
    return b"UNIT exitcheck %d %d\n" % (n, len(body)) + body


def recorded(conf):
    """Whether the JVM finished the AOT configuration: JDK 24's is a class list that ends with @cp lines, later ones' binary."""
    if not os.path.exists(conf):
        return False
    with open(conf, "rb") as f:
        text = f.read()
    return b"\n@cp " in text if text.startswith(b"#") else len(text) > 0


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("app")
    p.add_argument("test")
    p.add_argument("--apksim")
    a = p.parse_args()
    apksim = shlex.split(a.apksim) if a.apksim else [os.path.join(os.path.dirname(HERE), "apksim")]
    if "run" in apksim:  # (docker run: a worker reads its units on stdin)
        apksim.insert(apksim.index("run") + 1, "-i")
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="exit-check-"))
    conf, jar, perf = (os.path.join(tmp, n) for n in ("test.aotconf", "classes.jar", "perfdata"))
    with zipfile.ZipFile(jar, "w") as z:
        z.writestr("exit-check.txt", "")
    units = unit(1, PKG + "FailureBundleTest#a_passes") + unit(2, PKG + "EspressoTest#targetContextIsTheApp")
    # name, apksim's options, the tests, stdin, the environment, the exit status, the exit's line, what else must be printed
    runs = [("a passing test", [], PASSES, b"", {}, 0, QUICK, "OK (1 test)"),
            ("a test's sendStatus", [], ["-e", "class", PKG + "RunnerListenersTest#aTestReportsItsOwnStatus"], b"", {}, 0, QUICK,
             "INSTRUMENTATION_STATUS: stream=\nmeasurement from the test\n\nINSTRUMENTATION_STATUS_CODE: 0\n"),
            ("a failing test", [], FAILS, b"", {}, 1, QUICK, None),
            ("an Application that fails ahead of a class's fixtures", ["--jvm", "-Dharness.failOnCreate=true"],
             ["-e", "class", PKG + "ClassFixtureArgumentsTest"], b"", {}, 1, QUICK,
             ("\nINSTRUMENTATION_APKSIM_AHEAD: " + PKG + "ClassFixtureArgumentsTest\t", "\nINSTRUMENTATION_APKSIM_AHEAD:\n",
              "[apksim] setting up the first test ahead of its class's fixtures failed: java.lang.IllegalStateException")),
            ("a class whose fixtures fail in the first test's environment, then another", [],
             ["-e", "failFixtures", "true", "-e", "class", PKG + "ClassFixtureArgumentsTest," + PKG + "RunnerListenersTest"], b"", {},
             1, QUICK, ("Failures: 1\n", "java.lang.IllegalStateException: on purpose\n")),
            # What the suite's own runner throws crashes the instrumentation on a device: the tests run, and the run fails.
            ("a runner whose constructor throws", ["--jvm", "-Dharness.failRunner=constructor"], PASSES, b"", {}, 1, QUICK,
             RUNNER % ("making ", "", "constructor")),
            *((f"a runner whose {m} throws", [], PASSES + ["-e", "failRunner", m], b"", {}, 1, QUICK, RUNNER % ("", "." + m, m))
              for m in ("onCreate", "onStart", "finish")),
            # It is called after the results, with the app started once more: not the runner's fault when the app cannot.
            ("a runner with a finish of its own, and an app that starts once in a process", ["--jvm", "-Dharness.startsOnce=true"],
             PASSES, b"", {}, 0, QUICK, ("OK (1 test)", "HarnessRunner.finish was not called: the app did not start once more: "
                                         "java.lang.IllegalStateException: the app has started before")),
            ("a runner's finish left out", ["--jvm", "-Dapksim.runnerFinish=false"], PASSES + ["-e", "failRunner", "finish"], b"", {},
             0, QUICK, None),
            ("a runner whose onCreate selects tests", [], PASSES + ["-e", "lateFilter", "a.Filter"], b"", {}, 0, QUICK,
             "HarnessRunner.onCreate set the argument filter, after the tests were selected: it selects nothing"),
            # No app runs while this engine lists the tests. It says so, where the class would wait for the activity for ever.
            ("a @Parameters method that starts an activity", [], ["-e", "class", PKG + "OwnTestsActivityTest", "-e", "ownTests", "0"],
             b"", {}, 1, QUICK, ("The test class starts an activity (", "Run these tests with --engine art")),
            ("a worker after two units", ["--test-worker"], [], units, {}, 0, QUICK, "APKSIM_UNIT: exitcheck 2 "),
            ("a worker given no unit", ["--test-worker"], [], b"", {}, 0, QUICK, None),
            ("a pooled process given no test", ["--pooled"], [], b"", {}, 0, QUICK, None),
            ("--jvm " + HEAP, ["--jvm", HEAP], PASSES, b"", {}, 0, SLOW, "[gc,heap,exit"),
            ("--debug", ["--debug", "127.0.0.1:0"], PASSES, b"", {}, 0, SLOW, None)]
    if not a.apksim:
        record = {"APKSIM_APK_AOT": "build", "APKSIM_APK_AOT_JAR": jar,
                  "JAVA_TOOL_OPTIONS": f"-XX:AOTMode=record -XX:AOTConfiguration={conf} -Dapksim.mappedClassPath=false"}
        runs += [("JAVA_TOOL_OPTIONS=" + HEAP, [], PASSES, b"", {"JAVA_TOOL_OPTIONS": HEAP}, 0, SLOW, "[gc,heap,exit"),
                 ("--jvm -XX:+PerfDataSaveToFile", ["--jvm", "-XX:+PerfDataSaveToFile", "--jvm", "-XX:PerfDataSaveFile=" + perf], PASSES, b"", {}, 0,
                  SLOW, None),
                 ("recording a startup cache", [], PASSES, b"", record, 0, SLOW, None)]
    bad = 0
    try:
        for name, options, tests, stdin, env, status, line, printed in runs:
            cmd = apksim + ["--headless", "--jvm", "-Dapksim.exitMarks=true"] + options + ["--instrument", a.test] + tests + [a.app]
            r = subprocess.run(cmd, input=stdin, env=dict(os.environ, **env), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
            out = r.stdout.decode(errors="replace")
            left = [l for l in out.splitlines() if l.startswith(MARK)]
            problems = []
            if r.returncode != status:
                problems.append(f"exit status {r.returncode}, not {status}")
            if left != [line]:
                problems.append(f"expected {line!r}, got {left}")
            for p in printed if isinstance(printed, tuple) else (printed,) if printed else ():
                if p not in out:
                    problems.append(f"no {p!r} in the output")
                elif line == QUICK and not a.apksim and out.index(p) > out.index(line):
                    problems.append(f"{p!r} after the exit's line")
            if "JAVA_TOOL_OPTIONS" in env and conf in env["JAVA_TOOL_OPTIONS"] and not recorded(conf):
                problems.append("no whole AOT configuration was written")
            if any(perf in o for o in options) and not (os.path.exists(perf) and os.path.getsize(perf)):
                problems.append("no performance data was written")
            if problems:
                bad += 1
                print(out[-4000:])
            print(f"exit-check: {name}: {'; '.join(problems) or 'ok'}", flush=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
