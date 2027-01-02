#!/usr/bin/env python3
"""Checks instrument.py --workers (docs/workers.md) against the real runtime; pool-check.py's sibling.

Usage: workers-check.py APP.apk TEST.apk [--apksim CMD] [--local DIR] [-n WORKERS] [--engine apksim|art]

Runs the same tests in one process and with --workers (and --recycle-tests), two of them ending their process on purpose
(ProcessDeathTest with -e crashOnPurpose true) and two failing (FailureBundleTest with -e failOnPurpose true), and checks:
the same result for every test, each with one entry; only the two that ended their process fail with it, and what had
run before them in it kept its result; every entry says which worker ran the test and as which test there, no two alike, and no
process ran more tests than --recycle-tests allows; the suite's run listener heard one run start in each process, and one
finish in each that ended by itself (the test app's RecordingListener, through --test-outputs); the failing test's
bundle has worker.txt and a repro.sh that does not name --test-worker; and --replay-worker runs the same tests in the
same order before it, and it fails again. Then --workers auto on a budget of WORKERS slots (APKSIM_JOBS, docs/parallel.md): the same
results, never more slots held, and none once it is over. With --apksim (the Linux image), APP and TEST are paths that apksim sees and
--local is the folder they are in here. With --engine art each class with shared fixtures, and each other test, has a guest of
its own (docs/art.md), so the listener hears a run in each of those instead of one in each process. Exits 1 on any problem.
"""
import argparse, glob, os, re, shutil, subprocess, sys, tempfile, threading
import xml.etree.ElementTree as ET
import capacity

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = "dev.apksim.composeapp."
CLASSES = ["ThermalTest", "TestApkContextTest", "WallClockTest", "LeftOpenActivityTest", "RunnerListenersTest", "IgnoredTest",
           "IgnoredClassTest", "ParameterizedSkipTest", "FailureBundleTest", "ProcessDeathTest", "PopupTouchTest",
           "conformance.AppCallbacksConformanceTest"]
CRASHES = {(PKG + "ProcessDeathTest", "b_haltsTheProcess"), (PKG + "ProcessDeathTest", "d_ignoresInterruptsPastItsTimeout")}
FAILS = (PKG + "FailureBundleTest", "b_composeAssertionFails")
ALSO_FAILS = {(PKG + "FailureBundleTest", "c_failsWithDialogOpen")}
RECYCLE = 20
KEYS = ("worker", "worker_process", "worker_unit", "worker_position")


def run(a, name, out_local, out_seen, options, env=None):
    """One instrument.py run: (exit status, {(class, method): (result, where it ran, failure text, bundle)}, its XML)."""
    xml = os.path.join(out_local, name + ".xml")
    cmd = [sys.executable, os.path.join(HERE, "instrument.py"), a.app, a.test, "--xml", xml, "-e", "failOnPurpose", "true",
           "-e", "crashOnPurpose", "true", "--bundles", os.path.join(out_seen, name + "-bundles"), "--test-timeout", "300",
           # Without this --workers plans by the run before's times, which can cut a class whose later test needs the
           # earlier one in its process (LeftOpenActivityTest), so its result would change with the machine's speed.
           "--timings", "off"] + options
    if a.apksim:
        cmd += ["--apksim", a.apksim, "--bundles-local", os.path.join(out_local, name + "-bundles")]
    if a.engine != "apksim":
        cmd += ["--engine", a.engine]
    cmd += ["--", "--test-outputs", os.path.join(out_seen, name + "-outputs")]
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True,
                       env=dict(os.environ, **(env or {})))
    with open(os.path.join(out_local, name + ".log"), "w") as f:
        f.write(p.stdout + p.stderr)
    cases, problems = {}, []
    for c in ET.parse(xml).iter("testcase") if os.path.exists(xml) else ():
        props = {q.get("name"): q.get("value") for q in c.iter("property")}
        failure = c.find("failure")
        where = tuple(int(props["apksim." + k]) for k in KEYS) if "apksim.worker" in props else None
        t = (c.get("classname"), c.get("name"))
        if t in cases:
            problems.append(f"{name}: {t[0]}#{t[1]} has two entries")
        cases[t] = ("failed" if failure is not None else "skipped" if c.find("skipped") is not None else "passed", where,
                    (failure.text or "") if failure is not None else "", props.get("apksim.bundle"))
    print(f"{name}: exit {p.returncode}, {len(cases)} tests", file=sys.stderr)
    return p.returncode, cases, xml, problems


def budgeted(a, out_local, out_seen, only, one):
    """What is wrong with a --workers auto run whose processes share a.n slots of APKSIM_JOBS; [one]: the one-process run's results."""
    jobs = os.path.join(out_local, "jobs")
    gate, most, over = capacity.Gate(a.n, folder=jobs), [0], threading.Event()

    def look():
        while not over.wait(0.05):
            most[0] = max(most[0], gate.usage()[0])
    t = threading.Thread(target=look)
    t.start()
    try:
        code, got, _, problems = run(a, "budget", out_local, out_seen, only + ["--workers", "auto", "--group-size", str(RECYCLE), "--recycle-tests", str(RECYCLE)],
                                     dict(APKSIM_JOBS=str(a.n), APKSIM_JOBS_DIR=jobs))
    finally:
        over.set()
        t.join()
    with open(os.path.join(out_local, "budget.log")) as f:
        log = f.read()
    if code != 1 or {t: r[0] for t, r in got.items()} != {t: r[0] for t, r in one.items()}:
        problems.append(f"--workers auto: exit {code}, other results than one process for "
                        f"{sorted(t for t in set(one) | set(got) if one.get(t, (0,))[0] != got.get(t, (0,))[0])}")
    sized = re.search(r"^\d.* cores?\b.*: (\d+) workers?$", log, re.M)
    if not sized or not 1 <= int(sized[1]) <= a.n or {r[1][0] for r in got.values() if r[1]} - set(range(1, int(sized[1]) + 1)):
        problems.append(f"--workers auto with APKSIM_JOBS={a.n}: {sized[0] if sized else 'no number of workers printed'}")
    if not 1 <= most[0] <= a.n or gate.usage()[::2] != (0, 0):
        problems.append(f"APKSIM_JOBS={a.n}: {most[0]:g} slots held at most, {gate.usage()} held and waiting after the run")
    return problems


def retirement(a, out_local, out_seen):
    """A failure elsewhere in a process can mask its missing instrumentation footer. Recycle two clean workers."""
    cls = PKG + "RunnerListenersTest"
    tests = {(cls, "theRunnersListenerHearsTheTest"), (cls, "testStorageKeepsAnOutputFile")}
    options = ["-e", "class", ",".join("#".join(t) for t in sorted(tests)),
               "--workers", "1", "--group-size", "1", "--recycle-tests", "1", "--prewarm", "off"]
    code, got, _, problems = run(a, "retire", out_local, out_seen, options)
    places = {r[1][:2] for r in got.values() if r[1]}
    if code or set(got) != tests or any(r[0] != "passed" for r in got.values()) or len(places) != 2:
        problems.append(f"clean worker retirement: exit {code}, tests {sorted(got)}, processes {sorted(places)}")
    return problems


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("app")
    p.add_argument("test")
    p.add_argument("--apksim")
    p.add_argument("--local", help="with --apksim: the folder here that apksim sees as its working directory")
    p.add_argument("-n", type=int, default=2)
    p.add_argument("--engine", choices=("apksim", "art"), default="apksim")
    a = p.parse_args()
    if a.apksim and not a.local:
        p.error("--apksim needs --local DIR")
    out_local = tempfile.mkdtemp(prefix="workers-check-", dir=a.local)
    out_seen = os.path.basename(out_local) if a.local else out_local
    only = ["-e", "class", ",".join(PKG + c for c in CLASSES)]
    one_code, one, _, problems = run(a, "one", out_local, out_seen, only)
    code, got, xml, more = run(a, "workers", out_local, out_seen,
                               only + ["--workers", str(a.n), "--group-size", str(RECYCLE), "--recycle-tests", str(RECYCLE)])
    problems += more
    if len(one) < 40:
        problems.append(f"only {len(one)} tests: the suite's classes have moved?")
    if set(one) != set(got):
        problems.append(f"different tests: {sorted(set(one) ^ set(got))}")
    for t in sorted(set(one) & set(got)):
        if one[t][0] != got[t][0]:
            problems.append(f"{t[0]}#{t[1]}: {one[t][0]} in one process, {got[t][0]} in a worker: {got[t][2][:300]}")
    failed = {t for t, r in got.items() if r[0] == "failed"}
    if failed != CRASHES | ALSO_FAILS | {FAILS}:
        problems.append(f"failed {sorted(failed)}, expected {sorted(CRASHES | ALSO_FAILS | {FAILS})}")
    if one_code != 1 or code != 1:
        problems.append(f"exit {one_code} in one process, {code} with workers: expected 1 (four tests fail on purpose)")
    places = {t: r[1] for t, r in got.items()}
    if None in places.values():
        problems.append(f"no worker in the entries of {sorted(t for t, at in places.items() if at is None)}")
        places = {t: at for t, at in places.items() if at}
    if len(set((at[0], at[1], at[3]) for at in places.values())) != len(places):
        problems.append("two tests at one place of one process")
    if any(at[3] > RECYCLE for at in places.values()):
        problems.append(f"a process ran more than {RECYCLE} tests")
    processes = {at[:2] for at in places.values()}
    heard = [open(f).read().split("\n") for f in glob.glob(os.path.join(out_local, "workers-outputs", "**", "listener-runs", "*.txt"),
                                                         recursive=True)]
    started, finished = [sum(1 for lines in heard for line in lines if line.startswith(w)) for w in ("started", "finished")]
    if a.engine == "art":
        # The tests that ran, by the listener's own files, and each guest's run ended unless its test ended the process.
        # Tests that share a guest share its run, so there are at most as many runs as tests.
        tests = {os.path.basename(f) for f in glob.glob(os.path.join(out_local, "workers-outputs", "**", "listener-started", "*.txt"), recursive=True)}
        ended = {os.path.basename(f) for f in glob.glob(os.path.join(out_local, "workers-outputs", "**", "listener", "*.txt"), recursive=True)}
        if ended != tests - {f"{c}#{m}.txt" for c, m in CRASHES}:
            problems.append("listener test finishes did not match starts apart from the two crashes")
        problems += retirement(a, out_local, out_seen)
        whole = sum(lines == ["started", "finished", ""] for lines in heard)
        if not 0 < len(heard) <= len(tests) or started != len(heard) or whole != len(heard) - len(CRASHES):
            problems.append(f"the run listener heard {started} runs start and {whole} finish in {len(heard)} guests; {len(tests)} tests "
                            f"started, {len(CRASHES)} of them ended their process")
    elif len(heard) != len(processes) or started != len(processes) or finished != len(processes) - len(CRASHES):
        problems.append(f"the run listener heard {started} runs start and {finished} finish in {len(heard)} processes; {len(processes)} "
                        f"ran tests, {len(CRASHES)} of them ended by a test")
    bundle = got.get(FAILS, (None,) * 4)[3]
    texts = {n: "" for n in ("repro.sh", "worker.txt")}
    for n in texts:
        f = os.path.join(out_local, bundle, n) if bundle else ""
        if os.path.exists(f):
            with open(f) as fh:
                texts[n] = fh.read()
    if "#".join(FAILS) not in texts["repro.sh"] or "--test-worker" in texts["repro.sh"]:
        problems.append(f"the failing test's repro.sh is missing, does not name it or starts a worker: {texts['repro.sh'][-300:]}")
    before = sorted((at[3], t) for t, at in places.items() if at[:2] == places.get(FAILS, (0, 0))[:2] and at[3] < places[FAILS][3])
    if before and any(f"{c}#{m}\n" not in texts["worker.txt"] for _, (c, m) in before):
        problems.append(f"worker.txt does not name the {len(before)} tests before it: {texts['worker.txt'][:300]}")
    _, again, _, more = run(a, "replay", out_local, out_seen, ["--replay-worker", xml, "#".join(FAILS)])
    problems += more
    order = [t for _, t in sorted((r[1][3], t) for t, r in again.items() if r[1])]
    if order != [t for _, t in before] + [FAILS] or again.get(FAILS, (None,))[0] != "failed":
        problems.append(f"--replay-worker ran {order} and {FAILS[1]} {again.get(FAILS, (None,))[0]}; expected {before} before it")
    problems += budgeted(a, out_local, out_seen, only, one)
    for line in problems:
        print("FAIL " + line)
    if not problems:
        print(f"ok: {len(got)} tests, the same results in one process and in {len(processes)} processes of {a.n} workers; the "
              f"failing one replayed after the {len(before)} before it; the same with --workers auto on {a.n} slots of APKSIM_JOBS")
        shutil.rmtree(out_local, ignore_errors=True)
    else:
        print(f"logs in {out_local}")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
