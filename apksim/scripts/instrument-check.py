#!/usr/bin/env python3
"""Checks instrument.py's handling of a test process that dies mid-run, against a stand-in for apksim.

Usage: instrument-check.py. No apksim, APK or JVM needed: instrument.py runs with `--apksim "instrument-check.py
--fake"`, and this script then plays apksim --instrument, writing `am instrument -r` output for a made-up suite
(classes p.C000.., methods m0..) and dying where the scenario (CHECK_SCENARIO) says. It honours -e class, notClass,
log true and numShards/shardIndex as apksim does (a name of -e class that matches no test is a failed test), and counts its calls in CHECK_DIR. Each scenario checks the exit status, the processes
started, and the JUnit XML (one entry per test, the failures expected). The real thing is ProcessDeathTest, run with
`-e crashOnPurpose true` (CI's linux-smoke job). The hang-* scenarios check --test-timeout: the stand-in stops writing
and stays alive (with a child, and a JVM-style thread dump on SIGQUIT), and every process it started must be gone at
the end; *-docker ones run it through a stand-in `docker run` whose "container" is outside instrument.py's process
group, as a real one is, and so ends only by `docker rm -f`; interrupt-* send instrument.py a SIGINT (Ctrl-C) instead;
init-error-* list a class's initializationError, which --isolate and list-based shards leave out (--keep-class-errors).
*ahead* announce a process's first test before its class's fixtures (INSTRUMENTATION_APKSIM_AHEAD), as SimRunner.setUpAhead does.
unknown-* name such a class and method beside a real class, or alone (issue 1309), in each mode.
workers-* are --workers (docs/workers.md), auto-* the numbers instrument.py chooses, jobs-* APKSIM_JOBS (docs/parallel.md); "shares" plans its --shards split in this process.
The real thing is ProcessDeathTest with `-e hangOnPurpose true` and a --test-timeout (CI's linux-smoke job).
Every scenario also checks what the run says bounded it (accounting.py): each process counted once, and no CPU or memory
for docker clients (exec-docker: `docker exec`); descriptors runs more processes than it may have files open; account and account-reap check the sums
(workers-descriptors and workers-account the same for --workers), and `limits` the line naming the limit, on made-up runs.
`remembered` runs a suite again and again in one folder of remembered times (suitetimes.py).
"""
import argparse, concurrent.futures, contextlib, fcntl, gzip, io, json, math, os, random, re, signal, struct, subprocess, sys, tempfile, threading, time, zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(sys.argv[0]))
import accounting, capacity, suitetimes  # noqa: E402  (beside this script)


def selectors(s):
    """-e class/notClass as Instrument.selectorParts splits it (`\\,` and `\\\\` escapes), trimmed, blanks dropped."""
    out, part, i = [], "", 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s) and s[i + 1] in ",\\":
            part, i = part + s[i + 1], i + 1
        elif s[i] == ",":
            out, part = out + [part], ""
        else:
            part += s[i]
        i += 1
    return [p.strip() for p in out + [part] if p.strip()]


def java_hash(s):
    """Java's String.hashCode, which JUnit's Description.hashCode (its display name's) and so a test's shard use."""
    h = 0
    for ch in s:
        h = (31 * h + ord(ch)) & 0xFFFFFFFF
    return h - (1 << 32) if h >= 1 << 31 else h


def fake():
    args, e, i = sys.argv[2:], {}, 0
    while i < len(args):
        if args[i] == "-e":
            e[args[i + 1]] = args[i + 2]
            i += 3
        else:
            i += 1
    sc, state = os.environ["CHECK_SCENARIO"], os.environ["CHECK_DIR"]
    if "--pooled" in args:  # a process of --prewarm's pool: boots, then reads its test's -e pairs on stdin
        with open(os.path.join(state, "pooled"), "a+") as f:  # (locked: each process its own ordinal)
            fcntl.flock(f, fcntl.LOCK_EX)
            f.write(f"{os.getpid()}\n")
            f.flush()
            f.seek(0)
            n = len(f.read().split())
            fcntl.flock(f, fcntl.LOCK_UN)
        if sc == "pool-dies-waiting" and n == 2:
            print("dies while waiting for its test", file=sys.stderr)
            sys.exit(134)
        if sc == "pool-hangs-waiting" and n == 2:
            hang(state, "p.Pool", "boot")
        if sc.startswith("jobs"):
            time.sleep(0.1)
            busy("-")  # (booted: the slot it booted on is free again)
            print("[apksim] pool: ready, 100 ms after the JVM started", file=sys.stderr, flush=True)
        if sc == "interrupt-pool":
            # A shared lock only while waiting for a handover. A PID in "pooled" could already have run.
            with open(os.path.join(state, "waiting"), "a") as f:
                fcntl.flock(f, fcntl.LOCK_SH)
                data = sys.stdin.buffer.read()
        else:
            data = sys.stdin.buffer.read()
        if sc.startswith("jobs") and data:
            busy("+")
        if not data:  # not needed: gone without a word, as TestPool does
            with open(os.path.join(state, "pool-unused"), "a") as f:
                f.write(f"{os.getpid()}\n")
            if sc.startswith("jobs"):
                os._exit(0)
            return
        parts = data.decode("utf-8").split("\0")
        e.update(zip(parts[0:-1:2], parts[1::2]))
    if "--prepare" in args:  # fills the APKs' caches: beside the listing (-e log true), or as all this process does
        if sc.startswith("prepare-old") or sc == "prepare-workers-old":  # an apksim from before the option
            print("unknown option --prepare", file=sys.stderr)
            sys.exit(2)
        with open(os.path.join(state, "prepared"), "a") as f:
            f.write(f"{'list' if e.get('log') == 'true' else 'worker' if '--test-worker' in args else 'fill'}\n")
        if sc in FILL_COSTS:
            burn(BURNT)
        if sc.endswith("-slow"):  # (it ends at the SIGQUIT of --test-timeout, with no crash report)
            signal.signal(signal.SIGQUIT, lambda *_: os._exit(131))
            time.sleep(300)
        print("[apksim] prepare: " + ("the caches of 3 DEX files are filled already" if sc.endswith("-filled")
                                      else "stopped, the rest is translated on demand: held" if sc.endswith("-stopped")
                                      else "12 classes of 2 of 3 DEX files translated (40 ms)"), file=sys.stderr)
        if e.get("log") != "true" and "--test-worker" not in args:
            return
    if "--test-worker" in args:
        return fake_worker(args, e, sc, state)
    fake_run(args, e, sc, state)


def fake_worker(args, e, sc, state):
    """A process of --workers (docs/workers.md): reads units on stdin, each a line `UNIT nonce number length` and that
    many bytes of -e pairs, and runs each as fake_run does, with its end line after it, until stdin ends."""
    with open(os.path.join(state, "workers"), "a+") as f:  # (locked: each process its own ordinal)
        fcntl.flock(f, fcntl.LOCK_EX)
        f.write(f"{os.getpid()}\n")
        f.flush()
        f.seek(0)
        me = len(f.read().split())
        fcntl.flock(f, fcntl.LOCK_UN)
    counts = sc.startswith("jobs")  # (it uses a core while it boots and in its units, not between them)
    if counts:
        time.sleep(0.1)
        busy("-")
        COUNTED[0] = False
        print("[apksim] pool: ready, 100 ms after the JVM started", file=sys.stderr, flush=True)
    ran = read_units = 0
    while True:
        head = sys.stdin.buffer.readline().decode().split()
        if not head:
            break
        word, nonce, number, length = head
        assert word == "UNIT", head
        parts = sys.stdin.buffer.read(int(length)).decode("utf-8").split("\0")
        unit = dict(e, **dict(zip(parts[0:-1:2], parts[1::2])))
        listing = unit.get("log") == "true"
        if sc == "workers-startup" and not listing:
            print("dies at startup", file=sys.stderr)
            sys.exit(1)
        read_units += 1
        if sc == "workers-dies-waiting" and read_units == 1 and not listing and not os.path.exists(os.path.join(state, "died")):
            open(os.path.join(state, "died"), "w").close()  # (worker 2's: worker 1's process has listed the suite)
            print("dies before its first test", file=sys.stderr)
            sys.exit(134)
        if sc == "workers-start-fails" and not listing:  # no process can be started after the first two
            while len(read(os.path.join(state, "workers")).split()) < 2:
                time.sleep(0.01)
            try:
                os.remove(os.path.join(state, "launcher"))
            except FileNotFoundError:
                pass
            time.sleep(0.5 if "," in unit["class"] else 0)  # (one worker's start fails while the other's unit is out)
        if sc == "jobs-workers-board" and listing:  # (a slow fill: until the slots freed meanwhile have a process each)
            late = time.monotonic() + 30
            while len(read(os.path.join(state, "workers")).split()) < 4 and time.monotonic() < late:
                time.sleep(0.01)
            if time.monotonic() < late:
                open(os.path.join(state, "boarded"), "w").close()
        with open(os.path.join(state, "units"), "a") as f:
            f.write(f"{me} {'list' if listing else unit['class']}\n")
        # What these scenarios expect of both processes needs both to be given a unit, however late one of them is.
        both = {"workers-at-exit": lambda: len({line.split()[0] for line in read(os.path.join(state, "units")).splitlines()
                                                if not line.endswith(" list")}) == 2,
                "workers-dies-waiting": lambda: os.path.exists(os.path.join(state, "died"))}.get(sc)
        while both and not listing and not both():
            time.sleep(0.01)
        began = time.process_time()
        if counts:
            busy("+")
        fake_run(args, unit, sc, state, worker=True)
        if counts:
            busy("-")
        ran += not listing
        if sc == "workers-noise":  # an app that prints another unit's end, its own with a wrong nonce, and half a line
            print(f"APKSIM_UNIT: {number} 1\nAPKSIM_UNIT: {nonce[::-1]} {number} 1 2\nhalf a line, APKSIM_UNIT: ", end="")
        print(f"\nAPKSIM_UNIT: {nonce} {number} {began * 1000:.0f} {time.process_time() * 1000:.0f}", flush=True)
    if not ran:  # not needed: gone without a word, as TestWorker does
        return
    print("INSTRUMENTATION_RESULT: stream=\nINSTRUMENTATION_CODE: -1", flush=True)
    if sc == "workers-account":  # (a teardown's CPU counts too)
        burn(BURNT)
    if sc == "workers-recycle":  # (while the next process runs tests: the slot is that one's by then)
        time.sleep(1)
    if sc == "workers-at-exit":
        sys.exit(134)


def movie_stem(root, c, m):
    import hashlib
    return Path(root, c, m + "-" + hashlib.sha256(f"{c}#{m}".encode()).hexdigest()[:8])


def fake_bundle(args, state, c, m):
    """One failed group, then isolated retries. Death can precede capture or interrupt it."""
    bundle = movie_stem(args[args.index("--bundles") + 1], c, m)
    attempts = Path(state, m)
    with attempts.open("a") as f:
        f.write("x")
    attempt = attempts.stat().st_size
    if attempt > 1:
        if m == "m1":
            return False  # passing retry without a bundle
        if m == "m2" or m == "m4" and attempt == 3:
            if m == "m4" or attempt == 2:
                bundle.mkdir(parents=True, exist_ok=True)
                # A redacted placeholder and a truncated final write are both incomplete.
                partial = "parts: ([redacted])\n" if m == "m4" else "test: p.C000#m2\nparts:\n  scr"
                (bundle / "failure.txt").write_text(partial)
            print("died during retry", file=sys.stderr)
            sys.exit(134)
    bundle.mkdir(parents=True, exist_ok=True)
    for name in ("failure.txt", "screen.png", "logcat.txt", "threads.txt", "nodes.txt"):
        suffix = "\n  capture complete\n" if name == "failure.txt" else ""
        (bundle / name).write_text(f"{m} attempt {attempt}" + suffix)
    return m != "m0" or attempt == 1  # --bundles-on all can capture the passing retry


def fake_movie(args, sc, state, c, m):
    """Return whether the test fails. Like TestMovies, create each file exclusively."""
    movies = Path(args[args.index("--record-dir") + 1])
    stem = movie_stem(movies, c, m)
    avi, sidecar = stem.with_suffix(".avi"), stem.with_suffix(".json")
    outside = Path(state, "outside")
    outside.mkdir(exist_ok=True)
    target = outside / "target"
    if not target.exists():
        target.write_text('{"start_epoch_ms": 999}')
    if sc == "art-movie-links" and c == "p.Linked":
        stem.parent.symlink_to(outside, target_is_directory=True)
    stem.parent.mkdir(exist_ok=True)
    if sc == "art-movie-links":
        if m in ("m1", "m3"):
            (avi if m == "m1" else sidecar).symlink_to(target)
        if m in ("m2", "m4"):
            os.link(target, avi if m == "m2" else sidecar)
        if not avi.exists():
            avi.write_text("movie")
        if not sidecar.exists():
            sidecar.write_text('{"start_epoch_ms": 100}')
        return True

    attempts = Path(state, m)
    with attempts.open("a") as f:
        f.write("x")
    attempt = attempts.stat().st_size
    if m == "m4":  # no cleanup through links, including after a pass
        if attempt == 1:
            avi.symlink_to(target)
            os.link(target, sidecar)
        return attempt == 1
    failed = m != "m0" and (attempt < 3 or m != "m1")
    if m == "m1" and attempt == 1:
        # Only the bundle in the bundle root and the movie in the movie root belong to the previous attempt.
        bundle = movie_stem(args[args.index("--bundles") + 1], c, m)
        bundle.mkdir(parents=True)
        (bundle / "failure.txt").write_text("first failure")
        bundle.with_suffix(".avi").write_text("untouched")
        stem.mkdir()
        (stem / "keep").write_text("untouched")
    if (failed or args[args.index("--record") + 1] == "all") and not (m == "m3" and attempt == 3):
        try:
            with avi.open("x") as f:
                f.write(str(attempt))
            with sidecar.open("x") as f:
                json.dump({"start_epoch_ms": attempt}, f)
        except FileExistsError:
            pass  # the observer could not record the retry
    return failed


def fake_run(args, e, sc, state, worker=False):
    """Runs (or lists) what the -e arguments [e] select, writing am instrument's output. A [worker]'s unit ends without
    the run's end."""
    # The longest argument in UTF-8 bytes (Linux's limit, 131,072, counts bytes), each -e as the launcher passes it to
    # the JVM: one -Dapksim.instrument.KEY=VALUE.
    longest = max([len(f"-Dapksim.instrument.{k}={v}".encode("utf-8")) for k, v in e.items()]
                  + [len(a.encode("utf-8")) for a in args])
    with open(os.path.join(state, "calls"), "a") as f:
        f.write(f"{'list' if e.get('log') == 'true' else 'run'} {longest}\n")
    calls = sum(1 for line in open(os.path.join(state, "calls")) if line.startswith("run"))
    big = sc in ("big", "non-ascii", "balanced-big")
    pre = "com.example.averylongpackagenamefortheargumentlimit.feature." if big else "p."
    if sc == "non-ascii":  # 200 CJK characters a class name: ~60k characters for 299 classes, but ~180k bytes
        pre = "p." + "測試" * 100
    universe = [(f"{pre}C{c:03d}", f"m{m}") for c in range(300 if big else 3) for m in range(10 if big else 3)]
    if sc.startswith(("art-movie", "art-bundle")):
        universe = [("p.C000", f"m{i}") for i in range(5)]
        if sc == "art-movie-links":
            universe += [("../outside", "escape"), ("p.Linked", "linked")]
    if sc == "parameterized":  # JUnit Parameterized names: a comma (and here a backslash) in them
        universe = [("p.C000", m) for m in ("m0", "test[0: a, b]", "test[1: c\\d, e]", "m3")] + universe[3:]
    if sc in ("descriptors", "workers-descriptors"):
        universe = [(f"p.C{c:03d}", f"m{m}") for c in range(10) for m in range(10)]
    if any(os.path.basename(x) == "other-test.apk" for x in args):  # (suites-check.py: a suite of other classes)
        universe = [("q.C000", m) for _, m in universe[:3]]
    if sc.startswith(("init-error-only", "init-error-incomplete")):  # nothing but p.Empty's initializationError
        universe = []
    if sc == "renamed" and e.get("log") != "true":  # (suites-check.py: p.C000#m1's name is another in a test's process)
        universe = [(c, "m1x" if (c, m) == ("p.C000", "m1") else m) for c, m in universe]
    keep, drop = selectors(e.get("class", "")), selectors(e.get("notClass", ""))
    # init-error-*: p.Empty, a Parameterized class with no parameters, lists as one initializationError and runs nothing.
    empty = ("p.Empty", "initializationError")
    if sc == "unmatched-isolate":  # notClass leaves nothing of -e class: JUnit's "No tests found", listed as an error (a worker lists nothing)
        empty = ("org.junit.runner.manipulation.Filter", "initializationError")
    lists_empty = sc == "unmatched-isolate" or sc.startswith(("init-error", "workers-init-error")) and (
        not keep or empty[0] in keep or "#".join(empty) in keep)
    tests = [(c, m) for c, m in universe
             if c not in drop and f"{c}#{m}" not in drop and (not keep or c in keep or f"{c}#{m}" in keep)]
    if "numShards" in e:  # Instrument's shard: abs(description.hashCode() % numShards), Java's sign-of-dividend remainder
        n, i = int(e["numShards"]), int(e["shardIndex"])
        tests = [(c, m) for c, m in tests if abs(int(math.fmod(java_hash(f"{m}({c})"), n))) == i]
    # As Instrument's: a name of -e class that no test of the suite matches, one failed test each, shard or no shard.
    known = {x for c, m in universe + [empty] for x in (c, f"{c}#{m}")}
    unmatched = [tuple(x.split("#")) if "#" in x else (x, "initializationError") for x in keep if x and x not in known]

    def block(c, m, n, code, stack=None):
        print(f"INSTRUMENTATION_STATUS: class={c}\nINSTRUMENTATION_STATUS: current={n}\n"
              f"INSTRUMENTATION_STATUS: numtests={len(unmatched) + len(tests)}")
        if stack:
            print(f"INSTRUMENTATION_STATUS: stack={stack}")
        print(f"INSTRUMENTATION_STATUS: test={m}\nINSTRUMENTATION_STATUS_CODE: {code}")

    def report_unmatched():  # (first, in a run and in a listing)
        for n, (c, m) in enumerate(unmatched):
            block(c, m, n + 1, 1)
            block(c, m, n + 1, -2, "java.lang.Exception: No test matches -e class " + (c if m == "initializationError" else f"{c}#{m}"))

    if sc == "interrupt-spawn":  # slow to start: instrument.py is interrupted while it starts this process
        hang(state, "p.Startup", "boot")
    if e.get("log") == "true":
        if sc == "interrupt-parallel":  # the listing a shard starts after its process died: interrupted as it starts
            hang(state, "p.Listing", "list")
        if sc == "listing-fails":
            sys.exit(3)
        report_unmatched()
        for n, (c, m) in enumerate(tests + ([empty] if lists_empty else []), len(unmatched)):
            if (c, m) in IGNORED_TESTS.get(sc, ()) and e.get("apksimListIgnored") == "true":
                block(c, m, n + 1, 1)
                block(c, m, n + 1, -3)  # as Instrument's listing reports an @Ignore'd test when asked
                continue
            block(c, m, n + 1, 1)
            block(c, m, n + 1, 0)
        if sc.startswith("init-error-incomplete"):  # the listing dies before its end
            sys.exit(3)
        if not worker:
            print("INSTRUMENTATION_CODE: -1")
            sys.exit(1 if unmatched else 0)
        return
    if sc.startswith("init-error") and keep == ["#".join(empty)]:  # no method matches: no result at all
        print("No tests found matching class [p.Empty]", file=sys.stderr)
        sys.exit(1)
    if sc == "startup" or (sc == "rerun-startup" and calls > 1):
        print("dies at startup", file=sys.stderr)
        sys.exit(1)
    if sc == "hang-startup":
        hang(state, "p.Startup", "boot")
    if sc.startswith(("account", "workers-account")):  # a known amount of CPU, and for one test's process of memory
        blob = b"x" * (96 << 20) if ("p.C001", "m2") in tests else b""
        burn(BURNT)
    if sc == "workers-init-error" and lists_empty:  # (a worker runs it as one process does: it fails)
        block(*empty, 1, 1)
        block(*empty, 1, -2, "java.lang.Exception: Method notPublic() should be public")
    if sc in TOGETHER and tests:  # (0.05 s a test: a second process that starts late would come after them all)
        late = time.monotonic() + 30  # (and a limit that lets one in where two may come still fails the scenario)
        while most_busy(os.environ["CHECK_BUSY"]) < JOBS[sc] and time.monotonic() < late:
            time.sleep(0.01)
    report_unmatched()
    if "ahead" in sc.split("-") and not sc.startswith("jobs") and tests:  # the first test's environment is set up before its class's fixtures
        c, m = tests[0]
        print(f"INSTRUMENTATION_APKSIM_AHEAD: {c}\t{m}")
        first = (c, m) == (("p.C001", "m1") if sc in SHARDS else ("p.C000", "m0"))
        if first and sc.endswith("-dies") and once(state):
            print("dies in a setup ahead", file=sys.stderr)
            sys.exit(134)
        if first and "hang" in sc and once(state):
            hang(state, c, m)
        print(("half a line, " if sc == "ahead-half-line" else "") + "INSTRUMENTATION_APKSIM_AHEAD:")
        if sc == "ahead-fixtures-die":
            print("dies in @BeforeClass", file=sys.stderr)
            sys.exit(134)
        if sc == "ahead-fixtures-fail" and c == "p.C000":
            block(c, "null", 1, 1)
            block(c, "null", 1, -2, "java.lang.IllegalStateException: @BeforeClass failed")
            tests = [t for t in tests if t[0] != c]
    for n, (c, m) in enumerate(tests):
        if sc == "workers-bad-class" and c == "p.C001":
            print("exits in @BeforeClass", file=sys.stderr)
            sys.exit(134)
        if sc.startswith(("before-class", "workers-before-class")) and c == "p.C001":
            if n == 0 or tests[n - 1][0] != c:
                block(c, "null", n + 1, 1)
                block(c, "null", n + 1, -2, "java.lang.IllegalStateException: @BeforeClass failed")
            continue
        if sc == "before-class-skipped" and calls == 1 and (c, m) == ("p.C002", "m1"):
            continue  # no result at all, and the run still ends with INSTRUMENTATION_CODE
        if (sc == "before-class-unfinished-early" and calls == 1 and (c, m) == ("p.C002", "m1")
                or sc in ("unfinished-early", "after-class-unfinished") and calls == 1 and (c, m) == ("p.C000", "m1")
                or sc == "after-class-unfinished-same" and calls == 1 and (c, m) == ("p.C002", "m1")):
            block(c, m, n + 1, 1)  # started, never finished, and a later test does finish
            continue
        if sc == "before-class-unfinished" and (c, m) == ("p.C002", "m2"):
            block(c, m, n + 1, 1)  # started, never finished, and the run still ends with INSTRUMENTATION_CODE
            continue
        if sc in ("between-tests", "ahead-half-line") and calls == 1 and n == 2:
            print("dies between tests", file=sys.stderr)
            sys.exit(134)
        block(c, m, n + 1, 1)
        if sc.startswith("art-bundle"):
            failed = fake_bundle(args, state, c, m)
            block(c, m, n + 1, -2 if failed else 0, "java.lang.AssertionError: bundle" if failed else None)
            continue
        if sc.startswith("art-movie"):
            failed = fake_movie(args, sc, state, c, m)
            block(c, m, n + 1, -2 if failed else 0, "java.lang.AssertionError: movie" if failed else None)
            continue
        if sc in ("group-retry", "group-retry-fails", "group-fails", "workers-retry", "workers-retry-fails") and (c, m) == ("p.C001", "m1") and (len(tests) > 1 or sc.endswith("fails")):
            with open(os.path.join(state, "failed-shared" if len(tests) > 1 else "failed-alone"), "a") as f:
                f.write(f"{c}#{m}\n")  # fails beside its class's other tests (group-retry: only there)
            block(c, m, n + 1, -2, "java.lang.AssertionError: a neighbour's state")
            continue
        if sc in ("group-retry-dies", "group-dies", "group-dies-rest", "workers-dies", "workers-dies-retry", "workers-docker") and (c, m) == ("p.C000", "m1") and len(tests) > 1:
            print("dies in a shared process", file=sys.stderr)
            sys.exit(134)
        if (c, m) in IGNORED_TESTS.get(sc, ()):
            with open(os.path.join(state, "ignored-ran"), "a") as f:
                f.write(f"{c}#{m}\n")
            block(c, m, n + 1, -3)
            continue
        with open(os.path.join(state, "ran"), "a") as f:
            f.write(f"{c}#{m}\n")
        if sc == "interrupt-pool" and (c, m) == ("p.C000", "m0"):
            # Hold the other slot too, or it can consume the whole pool while m1 hangs.
            with open(os.path.join(state, "held"), "w") as f:
                f.write(f"{os.getpid()}\n")
            time.sleep(400)  # beyond both the readiness and exit deadlines
            sys.exit("not interrupted")
        if sc.startswith(("hang", "interrupt", "docker", "cidfile-hang", "workers-hang", "workers-interrupt")) and "ahead" not in sc and (c, m) == ("p.C000", "m1") and ran_before(state, f"{c}#{m}"):
            hang(state, c, m)
        if sc == "interrupt-parallel":  # shard 0 dies in its first test (C001#m1), and the other two hang in theirs
            if (c, m) == ("p.C001", "m1"):
                print("dies in a test", file=sys.stderr)
                sys.exit(134)
            hang(state, c, m)
        if sc.startswith("jobs"):
            time.sleep(0.05)
        if sc.startswith("remember"):  # C002's tests are the long ones
            sys.stdout.flush()
            time.sleep(0.2 if c == "p.C002" else 0.01)
            if sc == "remember-fails" and (c, m) == ("p.C002", "m1"):
                block(c, m, n + 1, -2, "java.lang.AssertionError: no")
                continue
        if sc == "slow":  # slower in all than --test-timeout, but each test well within it
            sys.stdout.flush()
            time.sleep(0.6)
        if {"during-test": calls == 1 and n == 1, "rerun-startup": n == 1, "big": calls == 1 and n == 1,
                "non-ascii": calls == 1 and n == 1, "pool-dies-in-test": (c, m) == ("p.C000", "m1"),
                # Shards run at once, so not by call count: the first time this test runs (in shard 0 of 3, first).
                "sharded-crash": (c, m) == ("p.C001", "m1") and ran_before(state, f"{c}#{m}"),
                "listing-fails": n == 1, "parameterized": calls == 1 and n == 0, "before-class": (c, m) == ("p.C002", "m1")}.get(sc, False):
            print("dies in a test", file=sys.stderr)
            sys.exit(134)
        block(c, m, n + 1, 0)
        if sc == "workers-after-class" and c == "p.C001" and (n + 1 == len(tests) or tests[n + 1][0] != c):
            block(c, "null", n + 1, 1)  # C001's @AfterClass fails, once for each of its slices
            block(c, "null", n + 1, -2, "java.lang.IllegalStateException: @AfterClass failed")
        if sc.startswith("after-class-unfinished") and calls == 1 and (c, m) == ("p.C002", "m2"):
            block(c, "null", n + 1, 1)  # C002's @AfterClass fails: one more result, which fills numtests
            block(c, "null", n + 1, -2, "java.lang.IllegalStateException: @AfterClass failed")
    if worker:
        return
    if sc == "reap-early-hang":
        print("APKSIM_EXIT: 1")  # guest output before the footer must not become the process status
    print("INSTRUMENTATION_CODE: -1")
    if sc == "reap-early-hang":
        print("APKSIM_EXIT: invalid")
    if sc in ("isolate-phases", "reap-early-hang"):
        # ART reports its marks before the status. Both readers may already have them at hand.
        print("[apksim] exit marks: fixture teardown", file=sys.stderr, flush=True)
        if sc == "isolate-phases":
            print("APKSIM_EXIT: 0", flush=True)
    if sc == "remember" and tests == [("p.C002", "m0")]:  # (a process's time, not its test's)
        sys.stdout.flush()
        time.sleep(2)
    if sc == "account-reap":  # its result, then a teardown that costs CPU and, for one process, outlives --reap-early
        print("APKSIM_EXIT: 0", flush=True)
        burn(BURNT)
        if ("p.C002", "m2") in tests:
            time.sleep(300)
    if sc == "reap-early-hang":  # reports its status as apksim does (-Dapksim.exitMarks), then a teardown that never ends
        print("APKSIM_EXIT: 0", flush=True)
        child = subprocess.Popen(["sleep", "300"])  # (holds the pipes too, as a child of the launcher could)
        with open(os.path.join(state, "pids"), "a") as f:
            f.write(f"{os.getpid()}\n{child.pid}\n")
        time.sleep(300)
    if sc == "at-exit" or (sc == "group-at-exit" and len(tests) > 1):
        sys.exit(134)


BURNT = 0.4  # account*: the CPU seconds a process with tests uses (account-reap: twice, before and after its result)


def burn(seconds):
    end = time.process_time() + seconds
    while time.process_time() < end:
        pass


COUNTED = [False]  # jobs-*: this process is using a core now, until it ends


def busy(sign):
    """jobs-*: a process starts (or goes on) using a core, or stops; the scenario's check adds them up."""
    with open(os.environ["CHECK_BUSY"], "a") as f:
        f.write(sign + "\n")


def most_busy(path):
    now = most = 0
    for sign in read(path).split():
        now += 1 if sign == "+" else -1
        most = max(most, now)
    return most


def hang(state, c, m):
    """A test that never ends, in a process that stays alive (and has a child) until it is killed. SIGQUIT prints a
    thread dump on stdout, as the JVM does: the test's thread, in JUnit code, and one that is not."""
    child = subprocess.Popen(["sleep", "300"])
    with open(os.path.join(state, "pids"), "a") as f:
        f.write(f"{os.getpid()}\n{child.pid}\n")

    sc = os.environ["CHECK_SCENARIO"]
    deep = sc in ("hang-long-stack", "hang-deep-cause", "hang-long-frame", "hang-long-frame-log",
                  "hang-long-frame-cause", "hang-long-message")
    # hang-long-chars: the first JUnit thread's 90 lines are over 45,000 characters (long qualified names).
    wide = sc == "hang-long-chars"
    if wide:
        deep_c = "".join(f"\tat org.robolectric.{'x' * 500}.frame{k}(Deep.java:{k})\n" for k in range(90))
    # hang-long-stack: stacks deeper than the text kept of them (issue 115), whose tops must survive the cut.
    bottom = "".join(f"\tat org.robolectric.Deep.frame{k}(Deep.java:{k})\n" for k in range(200)) if deep else ""

    def dump(*_):
        if wide:
            print(f'Full thread dump Fake VM:\n\n"main" #1 prio=5\n\tat {c}.{m}({c}.java:1)\n{deep_c}'
                  f'\tat org.junit.runners.ParentRunner.run(ParentRunner.java:1)\n\nJNI global refs: 1', flush=True)
            return
        print(f'Full thread dump Fake VM:\n\n"main" #1 prio=5\n   java.lang.Thread.State: TIMED_WAITING\n'
              f'\tat {c}.{m}({c}.java:1)\n{bottom}\tat org.junit.runners.ParentRunner.run(ParentRunner.java:1)\n\n'
              + (f'"SDK 37 Main Thread" #3 prio=5\n   java.lang.Thread.State: WAITING\n\tat p.Waiter.parked(Waiter.java:1)\n'
                 f'{bottom}\tat org.junit.runners.ParentRunner.run(ParentRunner.java:2)\n\n' if deep else "")
              + f'"Reference Handler" #2 daemon\n   java.lang.Thread.State: RUNNABLE\n\nJNI global refs: 1, weak refs: 0',
              flush=True)
    signal.signal(signal.SIGQUIT, dump)
    if deep:  # a stack on stderr longer than the tail kept of it, then quiet: the tail starts inside it
        if sc == "hang-deep-cause":  # a deep wrapper, then a one-frame cause
            print("noise before\njava.lang.RuntimeException: wrapper\n\tat p.Waiter.wrap(Waiter.java:7)\n" + bottom
                  + "Caused by: java.io.IOException: root cause message\n\tat p.Root.thrown(Root.java:9)\n",
                  file=sys.stderr, end="", flush=True)
        elif sc in ("hang-long-frame", "hang-long-frame-log"):  # the stack ends in one frame longer than the tail
            print("noise before\njava.lang.IllegalStateException: listener waited here\n\tat p.Waiter.stuckHere(Waiter.java:7)\n"
                  + bottom + f"\tat p.{'G' * 5000}.last(Gen.java:1)\n"
                  + ("[apksim] a short line after the stack\n" if sc == "hang-long-frame-log" else ""),
                  file=sys.stderr, end="", flush=True)
        elif sc == "hang-long-frame-cause":  # a deep wrapper ending in an oversized frame, then its cause, whose
            # second frame is oversized too, and a short line after the stack
            print("noise before\njava.lang.RuntimeException: wrapper\n\tat p.Waiter.wrap(Waiter.java:7)\n" + bottom
                  + f"\tat p.{'G' * 5000}.last(Gen.java:1)\n"
                  + "Caused by: java.io.IOException: root cause message\n\tat p.Root.thrown(Root.java:9)\n"
                  + f"\tat p.{'H' * 5000}.cause(Gen.java:2)\n[apksim] a short line after the stack\n",
                  file=sys.stderr, end="", flush=True)
        elif sc == "hang-long-message":  # a message of several lines (a VerifyError's details), then a deep stack
            print("noise before\n" + LONG_MESSAGE + "\tat p.Waiter.stuckHere(Waiter.java:7)\n" + bottom,
                  file=sys.stderr, end="", flush=True)
        else:
            print("noise before\njava.lang.IllegalStateException: listener waited here\n\tat p.Waiter.stuckHere(Waiter.java:7)\n"
                  + bottom, file=sys.stderr, end="", flush=True)
    else:
        print("hangs in a test", file=sys.stderr, flush=True)
    sys.stdout.flush()
    while True:
        time.sleep(1)


def fake_docker():
    """`docker run [--cidfile F] [--rm] [-v X] IMAGE ARGS...` and `docker rm -f ID`: the "container" (the stand-in apksim)
    runs in a session of its own, so it outlives a kill of this client, as a real container does, and its output
    comes through this client's pipes, so instrument.py sees the end of it when the client ends. In
    hang-docker-client-exits the client ends at the SIGQUIT (no sig-proxy), and in docker-client-dies it is killed by
    something else once the container hangs: either way the container goes on running."""
    args, state = sys.argv[2:], os.environ["CHECK_DIR"]
    if args[0] == "info":  # (a machine no test runs on: 5 cores, 11 GB)
        print("5 11811160064")
        return
    if args[:2] == ["rm", "-f"]:
        if os.environ["CHECK_SCENARIO"] == "interrupt-docker-cleanup":
            time.sleep(1)  # a slow stop, for the second SIGINT to land in
        with open(os.path.join(state, "docker-kills"), "a") as f:
            f.write(args[2] + "\n")
        os.killpg(int(args[2]), signal.SIGKILL)  # every process in the container
        return
    i, cidfile = 1, None
    while args[i].startswith("-"):
        if args[i] == "--cidfile":
            cidfile = args[i + 1]
        i += 2 if args[i] in ("--cidfile", "-v") else 1
    # (stdin reaches the container only with -i, as docker's: a pooled process needs it)
    child = subprocess.Popen([sys.executable, os.path.abspath(sys.argv[0]), "--fake"] + args[i + 1:],
                             stdin=None if "-i" in args[:i] else subprocess.DEVNULL,
                             start_new_session=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def relay(src, dst):
        while True:
            b = os.read(src, 65536)
            if not b:
                return
            os.write(dst, b)
            if dst == 2 and b"hangs in a test" in b and os.environ["CHECK_SCENARIO"] in ("docker-client-dies", "interrupt-docker-cleanup"):
                threading.Timer(0.5, os.kill, (os.getpid(), signal.SIGKILL)).start()  # (once stdout is relayed too)
    relays = [threading.Thread(target=relay, args=(child.stdout.fileno(), 1), daemon=True),
              threading.Thread(target=relay, args=(child.stderr.fileno(), 2), daemon=True)]
    for t in relays:
        t.start()
    with open(os.path.join(state, "pids"), "a") as f:
        f.write(f"{child.pid}\n")
    if cidfile:
        with open(cidfile, "x") as f:  # (docker refuses a cidfile that exists)
            f.write(str(child.pid))
    if os.environ["CHECK_SCENARIO"] != "hang-docker-client-exits":  # (there the client ends at it: see this file's end)
        signal.signal(signal.SIGQUIT, lambda *_: os.kill(child.pid, signal.SIGQUIT))  # docker's sig-proxy
    code = child.wait()
    for t in relays:
        t.join()
    sys.exit(code % 256)


def once(state):
    """Whether no process of the scenario has asked before."""
    try:
        os.close(os.open(os.path.join(state, "once"), os.O_CREAT | os.O_EXCL))
        return True
    except FileExistsError:
        return False


def ran_before(state, test):
    """Whether [test] ran only once so far (it was just recorded): a crash that a rerun must not repeat."""
    return open(os.path.join(state, "ran")).read().splitlines().count(test) == 1


# scenario: (exit status, apksim processes, entries, failed entries)
SCENARIOS = {
    "art-movie-links": (1, 1, 7, [f"p.C000#m{i}" for i in range(5)] + ["../outside#escape", "p.Linked#linked"]),
    "art-bundle-retry": (1, 10, 5, ["p.C000#m2", "p.C000#m3", "p.C000#m4"]),
    "art-movie-retry": (1, 9, 5, ["p.C000#m2", "p.C000#m3"]),
    "art-movie-failed": (1, 9, 5, ["p.C000#m2", "p.C000#m3"]),
    "startup": (1, 1, 1, ["(run)#incomplete"]),
    "during-test": (1, 3, 9, ["p.C000#m1"]),
    "between-tests": (1, 3, 10, ["(run)#incomplete"]),
    # The first test is announced and set up ahead of its class's fixtures. A process that dies or hangs in that setup
    # fails that test, and the rest run in a new one; the test then starting as usual is one test, and passes.
    "ahead": (0, 1, 9, []),
    "ahead-dies": (1, 3, 9, ["p.C000#m0"]),
    "hang-ahead": (1, 3, 9, ["p.C000#m0"]),
    "isolate-ahead-dies": (1, 10, 9, ["p.C000#m0"]),
    "group-ahead-dies": (1, 6, 9, ["p.C000#m0"]),  # --group-size 3: C000#m1 and #m2 then get a process each
    "sharded-ahead-dies": (1, 5, 9, ["p.C001#m1"]),  # shard 0's first test (of 3 shards)
    # The setup is over, so what comes after it is not that test's: its class's fixtures failing or ending the process,
    # and (half a line of the app's before the setup's end line) a process that dies between two later tests.
    "ahead-fixtures-fail": (1, 2, 7, ["p.C000#null"]),
    "ahead-fixtures-die": (1, 1, 1, ["(run)#incomplete"]),
    "ahead-half-line": (1, 3, 10, ["(run)#incomplete"]),
    "at-exit": (1, 1, 10, ["(run)#incomplete"]),
    "rerun-startup": (1, 3, 9, ["p.C000#m1"] + [f"p.C00{c}#m{m}" for c in range(3) for m in range(3)][2:]),
    "before-class": (1, 3, 7, ["p.C001#null", "p.C002#m1"]),
    # C001's @BeforeClass fails and the run ends: one Class#null for its 3 tests is no shortfall (no "(run)"), which the
    # suite's listing shows (numtests gives no count per class).
    "before-class-only": (1, 2, 7, ["p.C001#null"]),
    # As before-class-only, and C002#m2 starts but never ends: it fails, whatever C001's Class#null explains.
    "before-class-unfinished": (1, 2, 7, ["p.C001#null", "p.C002#m2"]),
    # As before-class-unfinished, the test that never ends (C002#m1) followed by one that does: it still fails, and is
    # not run again (it would pass).
    "before-class-unfinished-early": (1, 2, 7, ["p.C001#null", "p.C002#m1"]),
    # The same without a class-level failure: C000#m1 starts and never ends, the run goes on and ends.
    "unfinished-early": (1, 2, 9, ["p.C000#m1"]),
    # As unfinished-early, and C002's @AfterClass fails: its Class#null makes the results as many as numtests, and
    # C000#m1 still fails.
    "after-class-unfinished": (1, 2, 10, ["p.C000#m1", "p.C002#null"]),
    # The same, the test that never ends (C002#m1) in the class whose @AfterClass fails: it still gets its own entry.
    "after-class-unfinished-same": (1, 2, 10, ["p.C002#m1", "p.C002#null"]),
    # As before-class-only, and C002#m1 has no result at all: the listing finds it, and a new process runs it.
    "before-class-skipped": (1, 3, 8, ["(run)#incomplete", "p.C001#null"]),
    "listing-fails": (1, 2, 3, ["(listing)#incomplete", "p.C000#m1"]),
    "parameterized": (1, 3, 10, ["p.C000#m0"]),
    "big": (1, 3, 3000, ["com.example.averylongpackagenamefortheargumentlimit.feature.C000#m1"]),
    "non-ascii": (1, 4, 3000, ["p." + "測試" * 100 + "C000#m1"]),
    # --shards 3 (SHARDS): shard 0 is C001#m1, C001#m2, C002#m0; 1 is C000#m2, C001#m0, C002#m1; 2 the rest.
    "sharded": (0, 3, 9, []),
    # -e class p.C000,p.Nope,p.C001#no (issue 1309): C000's tests run, and the two other names each fail once.
    "unknown-class": (1, 1, 5, ["p.C001#no", "p.Nope#initializationError"]),
    "unknown-class-sharded": (1, 3, 5, ["p.C001#no", "p.Nope#initializationError"]),  # (every shard reports them)
    "unknown-class-timings": (1, 4, 5, ["p.C001#no", "p.Nope#initializationError"]),
    "unknown-class-isolate": (1, 4, 5, ["p.C001#no", "p.Nope#initializationError"]),
    "unknown-class-isolate-only": (1, 1, 1, ["p.Nope#initializationError"]),
    "unknown-class-affected": (1, 1, 2, ["p.C001#no", "p.Nope#initializationError"]),
    "sharded-crash": (1, 5, 9, ["p.C001#m1"]),  # shard 0 dies in its first test: it lists, and reruns the other two
    # --timings: a listing, then 3 shards of 7 s each (C000's three 5 s tests apart, the 1 s ones two to a shard).
    "balanced": (0, 4, 9, []),
    # 3,000 tests of long names over 2 shards by time: each shard's -e class list is two arguments' worth.
    # --isolate --shards 3 --shard 0 --timings: the same split, shard 0 (a 5 s test, C002's, listed after the 1 s ones, and two
    # 1 s ones) run a process a test, -j 1, the 5 s test first: a listing, then 3 processes.
    "balanced-isolate": (0, 4, 3, []),
    # The same, with distinct times and --order: the launch order is checked in full (interleave is the default).
    "balanced-isolate-longest": (0, 4, 3, []),
    "balanced-isolate-suite": (0, 4, 3, []),
    "balanced-big": (0, 5, 3000, []),
    # --affected-by: a change to C000.kt runs C000's tests and C002's, which the deps file has no record of.
    "affected": (0, 2, 6, []),
    # The same 6 tests over 8 shards, running shard 7 only: an empty job of a CI matrix passes, after the listing.
    "affected-empty-shard": (0, 1, 0, []),
    # --test-timeout 2: C000#m1 hangs the first time it runs. As during-test, with "timed out" for the reason.
    "hang": (1, 3, 9, ["p.C000#m1"]),
    "hang-startup": (1, 1, 1, ["(run)#incomplete"]),
    # As hang, the stacks on stderr and in the thread dump deeper than what is kept: each kept from its header down.
    "hang-long-stack": (1, 3, 9, ["p.C000#m1"]),
    "hang-long-chars": (1, 3, 9, ["p.C000#m1"]),  # the first JUnit thread alone is over the character limit
    "hang-long-frame": (1, 3, 9, ["p.C000#m1"]),  # the stack's last frame alone is longer than the tail kept
    "hang-deep-cause": (1, 3, 9, ["p.C000#m1"]),  # a wrapper deeper than the lines kept, then a cause of one frame
    "hang-long-frame-log": (1, 3, 9, ["p.C000#m1"]),  # as hang-long-frame, then a short line after the stack
    "hang-long-frame-cause": (1, 3, 9, ["p.C000#m1"]),  # as hang-deep-cause, with oversized frames and a line after
    "hang-long-message": (1, 3, 9, ["p.C000#m1"]),  # an exception message of several lines, then a deep stack
    "hang-sharded": (1, 5, 9, ["p.C000#m1"]),  # C000#m1 is in shard 2 (of 3): it lists, and reruns C002#m2
    # --isolate: every test's JUnit entry says how long its process took to start and to exit.
    "isolate-phases": (0, 10, 9, []),
    # isolate-ignored: p.C001#m1 and p.C002's three tests are @Ignore'd: the listing reports them ignored, and they
    # get no process (a listing and 5 processes).
    "isolate-ignored": (0, 6, 9, []),
    # --run-ignored: each gets its process, as before (a listing and 9 processes), and is reported ignored by it.
    "isolate-ignored-run": (0, 10, 9, []),
    # --group-size 3 --shards 2 --shard 1: the groups are C000's three tests (shard 0) and C001's two (shard 1), and the
    # @Ignore'd tests go round the shards in suite order, each to one: shard 1 reports C002#m0 and C002#m2 (issue 358).
    "isolate-ignored-sharded-group": (0, 2, 4, []),
    # --reap-early 2: every process reports its status and then hangs in its teardown. The slots free at once, the
    # processes (and their children) are killed after 2 s, and the script waits for that before it ends.
    "reap-early-hang": (0, 10, 9, []),
    "hang-isolate": (1, 10, 9, ["p.C000#m1"]),  # a listing, then a process a test
    "hang-docker": (1, 3, 9, ["p.C000#m1"]),
    # --isolate's pool (--prewarm, on by default with --isolate; isolate-phases and the other --isolate scenarios use it
    # too): the second pooled process to start (which test gets it is a race: "*", any one test) dies before it is handed its test
    # (the test fails as one whose process died at start-up; the dead one never records a call), hangs before reading it
    # (--test-timeout ends it), or dies in the test; pool-off runs isolate-phases cold; pool-docker through `docker run`
    # (which must get -i); interrupt-pool stops a run while pooled processes wait.
    "pool-dies-waiting": (1, 9, 9, ["*"]),
    "pool-hangs-waiting": (1, 9, 9, ["*"]),
    "pool-dies-in-test": (1, 10, 9, ["p.C000#m1"]),
    "pool-off": (0, 10, 9, []),
    "pool-docker": (0, 10, 9, []),
    "pool-deep": (0, 10, 9, []),
    "interrupt-pool": (130, 3, 0, []),  # the listing and the two occupied slots
    # The same with the SIGINT taken by another thread, so that it does not end the main thread's wait: what a signal
    # that comes just before that wait begins does (issue 1284).
    "interrupt-pool-missed": (130, tuple(range(2, 11)), 0, []),
    # The client ends at the SIGQUIT, before the kill, its container still running: it must be removed all the same.
    "hang-docker-client-exits": (1, 3, 9, ["p.C000#m1"]),
    # The client is killed (not by instrument.py) while its container hangs: the container must not outlive the run.
    "docker-client-dies": (1, 3, 9, ["p.C000#m1"]),
    "slow": (0, 1, 9, []),  # 0.6 s a test, 5.4 s in all: no kill
    # No limit, and a SIGINT (Ctrl-C) once C000#m1 hangs: the processes have sessions of their own, out of the
    # terminal's reach, so instrument.py must end them itself (and the container), then exit 130 with no report.
    "interrupt": (130, 1, 0, []),
    "interrupt-docker": (130, 1, 0, []),
    # INSTRUMENT_CHECK_SPAWN_DELAY holds instrument.py between starting a process and noting it for a stop, and the
    # SIGINT comes then: on the main thread (one process), and while a shard's worker starts its listing (--shards 3).
    "interrupt-spawn": (130, 1, 0, []),
    "interrupt-parallel": (130, (3, 4), 0, []),  # (a shard may be refused its start once the stop has begun)
    # As docker-client-dies, with INSTRUMENT_CHECK_CLEANUP_DELAY holding the main thread in that container's cleanup
    # (in its kill lock) when the SIGINT comes, whose handler then kills the same process; and a second SIGINT while
    # that stop's `rm -f` runs.
    "interrupt-docker-cleanup": (130, 1, 0, []),
    # A --cidfile of the user's in --apksim (the stand-in docker refuses one that exists, as docker does): over 2 shards
    # at once, and with a hang (--test-timeout 2) whose relaunch must start. The file gets the last container's ID.
    "cidfile-sharded": (0, 2, 9, []),
    "cidfile-hang": (1, 3, 9, ["p.C000#m1"]),
    # init-error-*: the listing also has p.Empty#initializationError (a Parameterized class with no parameters), which
    # the orchestrator's runner side drops. --isolate: a listing, then a process for each of the 9 real tests.
    "init-error-isolate": (0, 10, 9, []),
    # --keep-class-errors: p.Empty#initializationError gets its process too, which ends without a result.
    "init-error-isolate-keep": (1, 11, 10, ["p.Empty#initializationError"]),
    # The listing has nothing else: a run of no tests, which passes; kept, its one process fails.
    "init-error-only-isolate": (0, 1, 0, []),
    "init-error-only-isolate-keep": (1, 2, 1, ["p.Empty#initializationError"]),
    # A listing of only "No tests found" (notClass left nothing of -e class) is no class's error: the run fails.
    "unmatched-isolate": (1, 1, 0, []),
    "unmatched-workers": (1, 1, 0, []),
    # The same listing dying before its end still fails the run.
    "init-error-incomplete-isolate": (1, 2, 1, ["(listing)#incomplete"]),  # (listed again without filling caches)
    # The same over --shards 3 --timings (shards made from the listing): a listing, then 3 shards.
    "init-error-balanced": (0, 4, 9, []),
    "init-error-balanced-keep": (0, 4, 9, []),  # p.Empty is named in a shard's -e class, and runs nothing there
    "init-error-only-balanced": (0, 1, 0, []),
    "init-error-incomplete-balanced": (1, 2, 0, []),  # twice: "listing the suite failed", and no report
    # Filling the APKs' caches before processes run tests at once (apksim --prepare): by the listing with --isolate, by a
    # process of its own (PREPARED) with --shards, said when there was something to fill; not with --prepare off, one
    # process at a time, or containers with no folder over the image's cache (said once); an apksim that does not know
    # the option lists or runs without it.
    "prepare-isolate": (0, 10, 9, []),
    "prepare-filled": (0, 10, 9, []),
    "prepare-stopped": (0, 10, 9, []),  # another process's fill is stuck: the tests run all the same, and the run says so
    "prepare-slow": (0, 10, 9, []),  # the fill outlasts --test-timeout: the suite is listed again without it
    "prepare-off": (0, 10, 9, []),
    "prepare-one-at-a-time": (0, 10, 9, []),
    "prepare-shards": (0, 3, 9, []),
    "prepare-shards-off": (0, 3, 9, []),
    "prepare-old": (0, 10, 9, []),
    "prepare-old-shards": (0, 3, 9, []),
    "prepare-container": (0, 10, 9, []),
    "prepare-container-volume": (0, 10, 9, []),
    # --isolate --group-size 2: a listing, then each class's 3 tests in two processes (m0 and m1, then m2).
    "group": (0, 7, 9, []),
    # --group-size 3 --group-seconds 2 with every test timed at 1 s: a group ends at 2 s, so the same seven.
    "group-seconds": (0, 7, 9, []),
    # --isolate-classes 'C001$': C001's tests get a process each, the others' classes stay grouped.
    "group-alone": (0, 8, 9, []),
    # --group-size 3 --shards 2 --shard 0: groups are cut first and go whole to machines (issue 358): shard 0 has the
    # groups of C000 and C002 (a listing, then two processes), where a split of tests first gave each class's tests to both.
    "sharded-group": (0, 3, 6, []),
    # --retry-isolated 1: C001#m1 fails beside m0 and passes in a process of its own: the run passes, the entry is marked.
    "group-retry": (0, 8, 9, []),
    # The same, and it fails alone too: the run fails, with the second attempt's failure.
    "group-retry-fails": (1, 8, 9, ["p.C001#m1"]),
    # The shared process dies in C000#m1: m0 keeps its result, m1 runs again alone and passes.
    "group-retry-dies": (0, 8, 9, []),
    # Without --retry-isolated a failure in a group stands, and a test whose shared process died fails.
    "group-fails": (1, 7, 9, ["p.C001#m1"]),
    "group-dies": (1, 7, 9, ["p.C000#m1"]),
    # --group-size 3: C000's process dies in m1, so m2 never starts: it gets a process of its own, and is no retry.
    "group-dies-rest": (1, 5, 9, ["p.C000#m1"]),
    # Each group of two exits with 134 after its tests passed: nothing to put it on, so a failed "(run)" entry a group,
    # even with --retry-isolated (no test failed, so none is retried).
    # What bounded a run: groups of two from a pool, each process burning 0.4 CPU-s and C001#m2's holding 96 MB: the
    # run's CPU is its processes', each counted once. account-reap: every process burns as much again after its result
    # (--reap-early 2), and one never ends its teardown and is killed: that CPU counts too.
    "account": (0, 7, 9, []),
    "account-reap": (0, 10, 9, []),
    # 100 tests, each in a process with two pipes, at 128 files open at most: each one's are closed when it has ended.
    "descriptors": (0, 101, 100, []),
    # `--apksim "docker exec CONTAINER"` is a client too, though it starts no container.
    "exec-docker": (0, 1, 9, []),
    "group-at-exit": (1, 7, 12, [f"(run)#incomplete (the group starting at p.C00{c}#m0)" for c in range(3)]),
    # -j auto and --shards auto: as many as the printed line says (checked against the processes started).
    "auto-shards": (0, range(1, 10_000), 9, []),
    "auto-isolate": (0, 10, 9, []),
    # With a `docker run` launcher: sized for the engine's machine, not this one.
    "pool-docker-auto": (0, 10, 9, []),
    # APKSIM_JOBS: processes using a core at once, over the run's shards or its tests and its pool's boots.
    "jobs-shards": (0, 3, 9, []),
    "jobs-isolate": (0, 10, 9, []),
    "jobs-one-isolate": (0, 10, 9, []),
    # The same budget over two runs at once, and nothing for it to hold back with numbers given on the command line.
    "jobs-two-runs": (0, 3, 9, []),
}
PREPARED = {"prepare-isolate": "list", "prepare-filled": "list", "prepare-stopped": "list", "prepare-slow": "list", "prepare-workers-slow": "worker", "prepare-shards": "fill", "prepare-container-volume": "list",
            "prepare-workers": "worker", "prepare-workers-filled": "worker", "prepare-workers-stopped": "worker", "prepare-workers-affected": "list"}
FILL_COSTS = ("prepare-shards", "prepare-workers", "prepare-isolate")  # the fill burns BURNT CPU-s: in the run's account, before any test
# --workers 2 (docs/workers.md), each class cut at 2 tests unless said: scenario: (exit status, processes, units run,
# entries, failed entries). One process lists the suite and goes on to run it.
WORKERS = {
    "art-bundle-workers": (1, 9, 9, 5, ["p.C000#m2", "p.C000#m3", "p.C000#m4"]),
    "art-movie-workers": (1, 8, 8, 5, ["p.C000#m2", "p.C000#m3"]),
    "workers-unknown": (1, 2, 2, 5, ["p.C001#no", "p.Nope#initializationError"]),
    "workers-unknown-only": (1, (1, 2), 0, 1, ["p.Nope#initializationError"]),
    "workers": (0, 2, 6, 9, []),
    # The app prints lines like a unit's end, and half a line before the real one: no unit ends early or late.
    "workers-noise": (0, 2, 6, 9, []),
    # The process dies in C000#m1 (--group-size 3): m0 keeps its result, m1 fails, m2 runs in another process.
    "workers-dies": (1, (2, 3), 4, 9, ["p.C000#m1"]),
    "workers-docker": (1, (2, 3), 4, 9, ["p.C000#m1"]),
    # The same with --retry-isolated 1: m1 runs again in a process of its own, and passes.
    "workers-dies-retry": (0, (3, 4), 5, 9, []),
    # The second process dies before its first unit: that unit runs elsewhere, and the run still fails, with an entry.
    "workers-dies-waiting": (1, 3, 6, 10, ["(run)#incomplete (worker 2, process 1)"]),
    # Every process dies at its first unit: the run gives up after a few, and no test goes missing.
    "workers-startup": (1, (3, 4, 5, 6), 0, None, None),
    "workers-hang": (1, (2, 3), 4, 9, ["p.C000#m1"]),
    # As workers-dies and workers-hang, in the setup of C000#m0 ahead of its class's fixtures.
    "workers-ahead-dies": (1, (2, 3), 4, 9, ["p.C000#m0"]),
    "workers-hang-ahead": (1, (2, 3), 4, 9, ["p.C000#m0"]),
    "workers-at-exit": (1, 2, 6, 11, ["(run)#incomplete (worker 1, process 1)", "(run)#incomplete (worker 2, process 1)"]),
    # --recycle-tests 3: units of 2 and 1, so no process runs more than 3 tests (checked), and at least 3 are needed.
    "workers-recycle": (0, (3, 4, 5, 6, 7, 8), 6, 9, []),
    # --recycle-seconds so short that every unit gets a process.
    "workers-recycle-seconds": (0, (6, 7, 8, 9, 10), 6, 9, []),
    # --isolate-classes 'C001$': its three tests get a process each, booted ahead.
    "workers-alone": (0, (4, 5), 7, 9, []),
    "workers-retry": (0, 3, 7, 9, []),
    "workers-retry-fails": (1, 3, 7, 9, ["p.C001#m1"]),
    # A class that fails in @BeforeClass: each of its tests gets that failure, whichever slice it was in.
    "workers-before-class": (1, 2, 6, 9, ["p.C001#m0", "p.C001#m1", "p.C001#m2"]),
    # In @AfterClass: one Class#null for the class, though each of its two slices fails.
    "workers-after-class": (1, 2, 6, 10, ["p.C001#null"]),
    # A class that cannot run (initializationError) fails, as in one process; --isolate would leave it out.
    "workers-init-error": (1, 2, 7, 10, ["p.Empty#initializationError"]),
    # --workers 1 --group-size 1: every process given C001 exits before a test. That class is given up, and C002 runs.
    "workers-bad-class": (1, 4, 9, 12, [f"p.C001#m{m}" for m in range(3)]
                          + [f"(run)#incomplete (worker 1, process {n})" for n in (1, 2, 3)]),
    # --recycle-tests 2, and no process can be started after the first two: the run ends, with what was reported.
    "workers-start-fails": (1, 2, (1, 2, 3, 4), 10, None),
    "workers-ignored": (0, 2, 6, 9, []),
    # --timings: units of at most 2 s (--group-seconds), longest first (checked).
    "workers-timings": (0, 1, 7, 9, []),
    # --shards 2 --shard 1: whole units, three of the six.
    "workers-shard": (0, 2, 3, None, []),
    # --replay-worker: the two units an earlier run's XML gives C001#m1's process, up to that test, in its order.
    "workers-replay": (0, 1, 2, 3, []),
    "workers-affected": (0, 2, 4, 6, []),
    "workers-interrupt": (130, 2, None, 0, []),
    # What bounded a run (check_workers_account): C001's three tests alone in a process, the rest in units of two and one,
    # 0.4 CPU-s a unit and as much at the end of each process; C001#m2's holds 96 MB.
    "workers-account": (0, (4, 5), 7, 9, []),
    # Filling the APKs' caches (PREPARED): the first worker does, then lists the suite and runs its share; the process that
    # lists it where one does (--affected-by); nobody for one worker, or with --prepare off. An apksim that does not know
    # the option: that worker gets another process (the first ends before it is counted here).
    "prepare-workers": (0, 2, 6, 9, []),
    "prepare-workers-filled": (0, 2, 6, 9, []),
    "prepare-workers-stopped": (0, 2, 6, 9, []),
    "prepare-workers-slow": (0, 2, 6, 9, []),
    "prepare-workers-off": (0, 2, 6, 9, []),
    "prepare-workers-one": (0, 1, 6, 9, []),
    "prepare-workers-affected": (0, 2, 4, 6, []),
    "prepare-workers-old": (0, 2, 6, 9, []),
    # --recycle-tests 1: 100 processes and more, two or three pipes each, at 128 files open at most.
    "workers-descriptors": (0, tuple(range(100, 105)), 100, 100, []),
    # --workers auto: as many as the printed line says (checked).
    "auto-workers": (0, range(1, 10_000), 6, 9, []),
    # APKSIM_JOBS (JOBS): four workers and two slots: two run everything, the others give up waiting when the queue is empty.
    "jobs-workers": (0, 2, 6, 9, []),
    # One slot, handed from each process to the next; C001's tests alone in processes that cannot boot ahead, then can.
    "jobs-workers-recycle": (0, (3, 4, 5, 6), 6, 9, []),
    "jobs-workers-alone": (0, (4, 5), 7, 9, []),
    "jobs-workers-ahead": (0, (4, 5), 7, 9, []),
    # Four slots, three of them another's until the first worker is listing: the others' processes boot before it is done.
    "jobs-workers-board": (0, 4, 6, 9, []),
    # One worker whose --timings put C001's tests, alone, between the other classes': its own process waits meanwhile and
    # its slot's time is counted once; with a budget it waits in a place of the pool's, or ends when there is none.
    "workers-parked": (0, 4, 7, 9, []),
    "jobs-workers-parked": (0, 4, 7, 9, []),
    "jobs-workers-no-place": (0, 5, 7, 9, []),
    # Two runs of two workers on two slots, however they fall to them.
    "jobs-two-worker-runs": (0, (1, 2), 6, 9, []),
}
SCENARIOS.update({sc: (status, None, entries, failed) for sc, (status, _, _, entries, failed) in WORKERS.items()})
# --workers with what it cannot go with: the words its usage error must hold.
USAGE = {"--workers 2 --isolate": "one of them", "--workers 2 -j 3": "-j does not go with --workers", "--workers 0": "at least 1",
         "--recycle-tests 5": "need --workers", "--workers 2 --shards 2": "give --shard I", "--workers 2 -e log true": "-e log",
         "--workers 2 --reap-early 3": "--reap-early does not go", "--workers 2 --order suite": "--order does not go",
         "--workers 2 --exit": "--exit-marks does not go",
         "--workers 2 --group-seconds 3": "needs --timings", "--workers 2 --shards 2 --shard 0 -e numShards 3": "--shards sets",
         "--workers 2 --replay-worker x.xml p.C#m": "in one process", "--workers auto --isolate": "one of them",
         "--timings off --timings x.xml": "does not go with", "--workers auto --shards auto": "use --workers auto", "--workers auto --shards 2": "give --shard I", "--workers 2 -j auto": "-j does not go"}
JOBS = {"jobs-shards": 2, "jobs-isolate": 2, "jobs-one-isolate": 1, "jobs-two-runs": 2, "jobs-workers": 2, "jobs-workers-recycle": 1,
        "jobs-workers-alone": 2, "jobs-workers-ahead": 4, "jobs-two-worker-runs": 2, "jobs-workers-board": 4, "jobs-workers-parked": 1, "jobs-workers-no-place": 1}  # APKSIM_JOBS
TOGETHER = ("jobs-shards", "jobs-isolate", "jobs-two-runs", "jobs-workers", "jobs-workers-alone")  # as many at once as may be: their tests wait for it
# The slot-seconds these wait at least: a boot of 0.1 s and tests of 0.05 s each make 0.2 to 0.4, less on a loaded machine,
# where the processes that wait ask later.
WAITS = dict.fromkeys(("jobs-shards", "jobs-isolate", "jobs-workers", "jobs-workers-recycle"), 0.05)
PARKED = ("workers-parked", "jobs-workers-parked", "jobs-workers-no-place")
IGNORED_TESTS = {sc: {("p.C001", "m1"), ("p.C002", "m0"), ("p.C002", "m1"), ("p.C002", "m2")}
                 for sc in ("isolate-ignored", "isolate-ignored-run", "isolate-ignored-sharded-group", "workers-ignored")}
SHARDS = {"unknown-class-sharded": 3, "unknown-class-timings": 3, "prepare-shards": 3, "prepare-shards-off": 3, "prepare-old-shards": 3, "sharded": 3, "sharded-crash": 3, "sharded-ahead-dies": 3, "balanced": 3, "balanced-big": 2, "hang-sharded": 3, "interrupt-parallel": 3,
          "cidfile-sharded": 2, "init-error-balanced": 3, "init-error-balanced-keep": 3, "init-error-only-balanced": 3,
          "init-error-incomplete-balanced": 3, "auto-shards": "auto", "jobs-shards": 3, "jobs-two-runs": 3}
# When an interrupt-* scenario sends its SIGINT: once a process hangs, or, for these, once the process being started
# has noted its call (its first act), well inside the spawn delay.
INTERRUPT_WHEN = {"interrupt-spawn": lambda d: os.path.exists(os.path.join(d, "calls")),
                  "interrupt-parallel": lambda d: "list" in read(os.path.join(d, "calls"))}
# Seconds from ready to the SIGINT, and to a second one (None: none).
INTERRUPT_AFTER = {"interrupt-spawn": (0.1, None), "interrupt-parallel": (0.1, None),
                   "interrupt-docker-cleanup": (1.0, 0.3)}  # (the client dies 0.5 s after the hang; cleanup holds 2 s)
# instrument.py, with a thread that sends itself a SIGINT when run_scenario writes the file `interrupt`.
MISSED_SIGNAL = """import os, signal, sys, threading, time
sys.path.insert(0, os.path.dirname(sys.argv[1]))
del sys.argv[0]
import instrument
def interrupt():
    while not os.path.exists(os.path.join(os.environ["CHECK_DIR"], "interrupt")):
        time.sleep(0.02)
    signal.pthread_kill(threading.get_ident(), signal.SIGINT)
threading.Thread(target=interrupt, daemon=True).start()
sys.exit(instrument.main())
"""
# The failure text expected of a test that timed out: the reason, and the thread dump's JUnit thread (not the other).
TIMED_OUT = ["timed out after 2 s", "at p.C000.m1(p.C000.java:1)", "hangs in a test"]
# hang-long-stack's: the stderr stack's header and top frame, its bottom cut, and the second JUnit thread's top.
LONG_STACK = ["java.lang.IllegalStateException: listener waited here\n\tat p.Waiter.stuckHere(Waiter.java:7)\n",
              "more lines of this stack]", '"SDK 37 Main Thread" #3', "at p.Waiter.parked(Waiter.java:1)"]
# hang-deep-cause's: the wrapper's header, and the cause's header and frame past the wrapper's cut lines.
DEEP_CAUSE = ["java.lang.RuntimeException: wrapper\n", "more lines of this stack]",
              "Caused by: java.io.IOException: root cause message\n\tat p.Root.thrown(Root.java:9)\n"]
# hang-long-message's exception: its header and message, every line of which must be kept, before the frames.
LONG_MESSAGE = ("java.lang.VerifyError: Bad type on operand stack\nException Details:\n  Location:\n"
                "    p/Waiter.stuckHere()V @5: invokevirtual\n  Reason:\n"
                "    Type 'java/lang/Object' (current frame, stack[0]) is not assignable to 'p/Waiter'\n"
                "  Current Frame:\n    bci: @5\n    flags: { }\n")


def extra_args(sc, d):
    """Scenario arguments that need files: timings XML, a deps file."""
    if sc.startswith("art-bundle"):
        mode = ["--workers", "1"] if sc in WORKERS else ["--isolate", "-j", "1", "--prewarm", "off"]
        return mode + ["--engine", "art", "--timings", "off", "--group-size", "5", "--retry-isolated", "2",
                       "--bundles", os.path.join(d, "bundles"), "--", "--bundles-on", "all"]
    if sc.startswith("art-movie"):
        out = ["--engine", "art", "--timings", "off", "--record", "failed" if sc.endswith("failed") else "all",
               "--record-dir", os.path.join(d, "movies"), "--bundles", os.path.join(d, "bundles")]
        if sc != "art-movie-links":
            out += ["--group-size", "5", "--retry-isolated", "2"]
            out += ["--workers", "1"] if sc in WORKERS else ["--isolate", "-j", "1", "--prewarm", "off"]
        return out
    if "unknown" in sc:  # a real class, one that is not there, and a method a real one does not have
        out = ["-e", "class", "p.Nope" if sc.endswith("-only") else "p.C000,p.Nope,p.C001#no"]
        if "-isolate" in sc:
            out += ["--isolate", "-j", "3"]
        if sc.startswith("workers"):
            out += ["--workers", "2", "--group-size", "2"]
        if "-timings" in sc:
            xml = os.path.join(d, "timings.xml")
            with open(xml, "w") as f:
                f.write('<testsuite><testcase classname="p.C000" name="m0" time="1.0"/></testsuite>')
            out += ["--timings", xml]
        if "-affected" in sc:  # (a change that reaches none of the named class's tests)
            deps = os.path.join(d, "deps.json.gz")
            doc = {"version": 1, "apks": [], "packages": ["p/"], "named": 1.0, "classes": ["p/C000", "p/C001"],
                   "sources": {"p/C000.kt": [0], "p/C001.kt": [1]}, "tests": {f"p.C000#m{m}": [0] for m in range(3)}}
            with gzip.open(deps, "wt") as f:
                json.dump(doc, f)
            out += ["--affected-by", deps, "--changed", "app/src/main/kotlin/p/C001.kt"]
        return out
    if sc in WORKERS:
        return worker_args(sc, d)
    if sc in ("pool-dies-waiting", "pool-hangs-waiting"):
        return ["--isolate", "-j", "1", "--test-timeout", "2"]
    if sc in ("pool-dies-in-test", "pool-docker", "interrupt-pool", "interrupt-pool-missed"):
        return ["--isolate", "-j", "2"] + (["--test-timeout", "0"] if sc.startswith("interrupt") else [])
    if sc in ("pool-off", "pool-deep"):
        return ["--isolate", "-j", "3", "--prewarm", "off" if sc == "pool-off" else "5"]
    if sc in ("auto-isolate", "jobs-one-isolate", "pool-docker-auto"):
        return ["--isolate"] + (["-j", "auto"] if sc != "jobs-one-isolate" else [])  # (-j is APKSIM_JOBS by default)
    if sc == "jobs-isolate":
        return ["--isolate", "-j", "4"]
    if sc == "isolate-phases":
        return ["--isolate", "-j", "3", "--exit-marks"]
    if sc == "isolate-ahead-dies":
        return ["--isolate", "-j", "3"]
    if sc == "descriptors":
        return ["--isolate", "-j", "4"]
    if sc == "account":
        return ["--isolate", "-j", "2", "--group-size", "2"]
    if sc == "account-reap":
        return ["--isolate", "-j", "3", "--reap-early", "2"]
    if sc.startswith("prepare"):
        return (["--isolate", "-j", "1" if sc == "prepare-one-at-a-time" else "3"] if sc not in SHARDS else []) + (
            ["--prepare", "off"] if sc.endswith("-off") else ["--test-timeout", "4"] if sc.endswith("-slow") else [])
    if sc.startswith("group"):
        out = ["--isolate", "-j", "2", "--group-size", "3" if sc in ("group-seconds", "group-dies-rest", "group-ahead-dies") else "2"]
        if sc == "group-seconds":
            xml = os.path.join(d, "timings.xml")
            with open(xml, "w") as f:
                f.write("<testsuite>" + "".join(f'<testcase classname="p.C{c:03d}" name="m{m}" time="1.0"/>'
                                                for c in range(3) for m in range(3)) + "</testsuite>")
            out += ["--group-seconds", "2", "--timings", xml, "--order", "suite"]
        if sc == "group-alone":
            out += ["--isolate-classes", "C001$"]
        if sc.startswith("group-retry") or sc == "group-at-exit":
            out += ["--retry-isolated", "1"]
        return out
    if sc == "sharded-group":
        return ["--isolate", "-j", "2", "--group-size", "3", "--shards", "2", "--shard", "0", "--prewarm", "off"]
    if sc.startswith("isolate-ignored"):
        return (["--isolate", "-j", "3"] + (["--run-ignored"] if sc.endswith("-run") else [])
                + (["--group-size", "3", "--shards", "2", "--shard", "1", "--prewarm", "off"] if sc.endswith("-sharded-group") else []))
    if sc == "reap-early-hang":
        return ["--isolate", "-j", "3", "--reap-early", "2", "--exit-marks"]
    if sc == "unmatched-isolate":
        return ["--isolate", "-j", "3", "-e", "class", "p.C000", "-e", "notClass", "p.C000"]
    if sc == "unmatched-workers":
        return ["--workers", "2", "-e", "class", "p.C000", "-e", "notClass", "p.C000"]
    if sc.startswith("init-error") and "isolate" in sc:
        return ["--isolate", "-j", "3"] + (["--keep-class-errors"] if sc.endswith("-keep") else [])
    if "balanced" in sc:
        xml = os.path.join(d, "timings.xml")
        with open(xml, "w") as f:
            f.write("<testsuite>" + "".join(f'<testcase classname="p.C{c:03d}" name="m{m}" time="{(5 if c == (2 if sc.startswith("balanced-isolate") else 0) else 1) + (0.1 * (3 * c + m) if sc.startswith("balanced-isolate") else 0)}"/>'
                                            for c in range(3) for m in range(3)) + "</testsuite>")
        return (["--timings", xml] + (["--keep-class-errors"] if sc.endswith("-keep") else [])
                + (["--isolate", "-j", "1", "--shards", "3", "--shard", "0"] if sc.startswith("balanced-isolate") else [])
                + (["--order", sc.split("-")[-1] + ("-first" if sc.endswith("longest") else "")] if sc in ("balanced-isolate-longest", "balanced-isolate-suite") else []))
    if sc.startswith("interrupt"):
        return ["--test-timeout", "0"]
    if sc.startswith("hang") or sc in ("slow", "cidfile-hang"):
        return (["--test-timeout", "2"] + (["--isolate", "-j", "3"] if sc == "hang-isolate" else [])
                + (["--bundles", os.path.join(d, "bundles")] if sc == "hang" else []))
    if sc.startswith("affected"):
        deps = os.path.join(d, "deps.json.gz")
        doc = {"version": 1, "apks": [], "packages": ["p/"], "named": 1.0, "classes": ["p/C000", "p/C001"],
               "sources": {"p/C000.kt": [0], "p/C001.kt": [1]},
               "tests": {f"p.C00{c}#m{m}": [c] for c in range(2) for m in range(3)}}
        with gzip.open(deps, "wt") as f:
            json.dump(doc, f)
        return (["--affected-by", deps, "--changed", "app/src/main/kotlin/p/C000.kt"]
                + (["--shards", "8", "--shard", "7"] if sc == "affected-empty-shard" else []))
    return []


def worker_args(sc, d):
    xml = os.path.join(d, "earlier.xml")
    if sc == "workers-replay":
        at = {("p.C002", "m0"): (1, 1, 2, 1), ("p.C002", "m1"): (1, 1, 2, 2), ("p.C000", "m0"): (2, 1, 1, 1),
              ("p.C001", "m1"): (1, 1, 3, 3), ("p.C001", "m2"): (1, 1, 3, 4), ("p.C000", "m1"): (1, 2, 1, 1)}
        with open(xml, "w") as f:
            f.write("<testsuite>" + "".join(
                f'<testcase classname="{c}" name="{m}"><properties>' + "".join(
                    f'<property name="apksim.{k}" value="{v}"/>' for k, v in
                    zip(("worker", "worker_process", "worker_unit", "worker_position"), w)) + "</properties></testcase>"
                for (c, m), w in at.items()) + "</testsuite>")
        return ["--replay-worker", xml, "p.C001#m1"]
    three = sc in ("workers-dies", "workers-dies-retry", "workers-hang", "workers-docker", "workers-ahead-dies", "workers-hang-ahead")
    out = ["--workers", "2", "--group-size", "3" if three else "2"]
    if sc in ("workers-dies-retry", "workers-retry", "workers-retry-fails"):
        out += ["--retry-isolated", "1"]
    if sc in ("workers-hang", "workers-hang-ahead", "workers-interrupt"):
        out += ["--test-timeout", "0" if sc == "workers-interrupt" else "2"]
    if sc in ("auto-workers", "jobs-workers", "jobs-workers-board"):
        out[1] = "auto" if sc == "auto-workers" else "4"
    if sc in PARKED:
        with open(xml, "w") as f:
            f.write("<testsuite>" + "".join(f'<testcase classname="p.C{c:03d}" name="m{m}" time="{t}"/>'
                                            for c, t in enumerate((5, 2, 0.1)) for m in range(3)) + "</testsuite>")
        out[1] = "1"
        out += ["--timings", xml, "--group-seconds", "100", "--isolate-classes", "C001$", "--prewarm", "off"]
    if sc.startswith(("workers-recycle", "jobs-workers-recycle")):
        out += ["--recycle-seconds", "0.0001"] if sc.endswith("seconds") else ["--recycle-tests", "3"]
    if sc in ("workers-alone", "workers-account", "jobs-workers-alone", "jobs-workers-ahead"):
        out += ["--isolate-classes", "C001$"]
    if sc == "workers-descriptors":
        out[1], out[3] = "4", "1"
        out += ["--recycle-tests", "1"]
    if sc == "workers-bad-class":
        out[1], out[3] = "1", "1"
    if sc == "workers-start-fails":
        out += ["--recycle-tests", "2"]
    if sc == "workers-shard":
        out += ["--shards", "2", "--shard", "1"]
    if sc == "workers-timings":
        with open(xml, "w") as f:
            f.write("<testsuite>" + "".join(f'<testcase classname="p.C{c:03d}" name="m{m}" time="{0.5 + c + m / 10}"/>'
                                            for c in range(3) for m in range(3)) + "</testsuite>")
        out += ["--timings", xml, "--group-seconds", "2"]
        out[1], out[3] = "1", "5"
    if sc == "prepare-workers-one":
        out[1] = "1"
    if sc == "prepare-workers-off":
        out += ["--prepare", "off"]
    if sc == "prepare-workers-slow":
        out += ["--test-timeout", "4"]
    if sc.endswith("workers-affected"):
        out += extra_args("affected", d)
    return out


def check_workers_account(sc, xargs, values, run, stderr):
    """A --workers run's account: its slots are its workers, never more of them busy than there are, and no advice that is
    for shards; each test's CPU is its unit's, and only a test alone in its process has that process's memory."""
    slots = xargs[xargs.index("--workers") + 1] if "--workers" in xargs else "1"  # (--replay-worker: one process)
    if slots == "auto":
        slots = run.get("apksim.run.slots", "0")
    busy, wall = (float(run.get("apksim.run." + k, 0)) for k in ("slot_seconds_busy", "wall_seconds"))
    block = stderr[stderr.rfind("what bounded this run:"):].split("\n\n")[0]
    out = [p for p, bad in [
        (f"{run.get('apksim.run.slots')} slots, expected {slots}", run.get("apksim.run.slots") != slots),
        ("not said to be workers", sc != "workers-replay" and f"  slots   {slots} (--workers) on " not in block),
        (f"{busy} slot-seconds busy in {wall} s of {slots} slots", not 0 < busy <= int(slots) * wall + 0.01),
        ("advice for shards", "shard" in block or sc == "workers-timings" and "--timings" in block),
    ] if bad]
    if sc == "workers-account":
        cpu = {t: float(v.get("apksim.cpu_seconds", 0)) for t, v in values.items()}
        if any(cpu[t] < s * BURNT for t, s in (("p.C000#m2", 1), ("p.C002#m2", 1), ("p.C000#m0", 0.5), ("p.C001#m0", 2), ("p.C001#m2", 2))):
            out.append(f"a test's CPU is not its unit's and its process's: {cpu}")
        peaks = {t: float(v["apksim.peak_rss_mb"]) for t, v in values.items() if "apksim.peak_rss_mb" in v}
        # (On an overloaded machine the last unit may be the only one of a process of its own: that test has a peak too.)
        at = [(v.get("apksim.worker"), v.get("apksim.worker_process")) for v in values.values()]
        alone = {t for t, v in values.items() if at.count((v.get("apksim.worker"), v.get("apksim.worker_process"))) == 1}
        if not {f"p.C001#m{m}" for m in range(3)} <= set(peaks) <= alone or not peaks["p.C001#m2"] > 90 > peaks["p.C001#m0"]:
            out.append(f"peaks of memory: {peaks}")
    return out


def check_workers(sc, d, texts, values, stderr):
    """What a --workers scenario must show besides its results: its processes and units, and where each test ran."""
    _, processes, units, _, _ = WORKERS[sc]
    started = read(os.path.join(d, "workers")).split()
    ran = [line.split(" ", 1) for line in read(os.path.join(d, "units")).splitlines()]
    units_run = [(n, u) for n, u in ran if u != "list"]
    if sc == "workers-interrupt":
        return []
    out = [] if len(started) in (processes if isinstance(processes, (tuple, range)) else (processes,)) else [f"{len(started)} processes, expected {processes}"]
    if len(units_run) not in (units if isinstance(units, tuple) else (units,)):
        out.append(f"{len(units_run)} units, expected {units}: {units_run}")
    if [u for _, u in ran].count("list") != (0 if sc == "workers-replay" or sc.endswith("workers-affected") else 1):
        out.append(f"listed {ran}")
    places = {t: tuple(v.get("apksim." + k) for k in ("worker", "worker_process", "worker_position")) for t, v in values.items()
              if not t.startswith("(") and not t.endswith("#null") and t not in ("p.C001#no", "p.Nope#initializationError")}
    if sc not in ("workers-startup", "workers-before-class", "workers-bad-class", "workers-start-fails") and any(None in p for p in places.values()):
        out.append(f"a test with no worker in its entry: {places}")
    if sc != "workers-startup" and len(set(places.values()) - {(None,) * 3}) != len([p for p in places.values() if None not in p]):
        out.append(f"two tests in one place: {places}")
    if sc == "workers-recycle" and any(int(p[2]) > 3 for p in places.values()):
        out.append(f"a process ran more than 3 tests: {places}")
    if sc == "workers-dies-retry" and values["p.C000#m1"].get("apksim.retried") != "1":
        out.append("the retried test is not marked")
    if sc in ("workers-dies", "workers-docker") and "exited (134) while this test was running" not in texts["p.C000#m1"]:
        out.append(f"the failure does not say the process died: {texts['p.C000#m1'][:200]}")
    if sc == "workers-hang" and any(w not in texts["p.C000#m1"] for w in TIMED_OUT):
        out.append(f"the failure does not show the hang: {texts['p.C000#m1'][:500]}")
    if sc == "workers-startup" and (len(values) < 9 or not all("not run" in texts[t] for t in places)):
        out.append(f"not every test is reported as not run: {sorted(values)}")
    if sc == "jobs-workers-board":
        if not os.path.exists(os.path.join(d, "boarded")):
            out.append("slots freed while the suite was listed got no process until it was")
    if sc in ("workers-alone", "jobs-workers-alone", "jobs-workers-ahead") + PARKED:
        shared = [n for n, u in units_run if "C001" not in u]
        alone = [n for n, u in units_run if "C001" in u]
        if len(set(alone)) != 3 or set(alone) & set(shared):
            out.append(f"C001's tests did not get a process each: {units_run}")
    if sc == "workers-timings":
        order = [u for _, u in units_run]
        if order != sorted(order, key=lambda u: -sum(0.5 + int(x[3:6]) + int(x[-1]) / 10 for x in u.split(","))):
            out.append(f"not longest first: {order}")
    if sc == "workers-shard" and not 4 <= len(places) <= 5:
        out.append(f"{len(places)} tests of 9 in one of two shards")
    if sc == "workers-replay" and [u for _, u in units_run] != ["p.C002#m0,p.C002#m1", "p.C001#m1"]:
        out.append(f"replayed {units_run}")
    if sc == "workers-start-fails":
        not_run = [t for t in places if "not run: instrument.py could not go on" in texts[t]]
        if len(not_run) + sum(len(u.split(",")) for _, u in units_run) != 9 or "No such file" not in texts.get("(run)#incomplete (workers)", ""):
            out.append(f"{not_run} reported not run after {units_run}: {sorted(texts)}")
    if sc == "workers-dies" and "--replay-worker" not in stderr:
        out.append("no word of how to replay the failed test")
    return out


def check_usage(item):
    """A combination --workers refuses: exit 2, no process started, and the reason."""
    given, words = item
    with tempfile.TemporaryDirectory() as d:
        r = subprocess.run([sys.executable, os.path.join(HERE, "instrument.py"), "--apksim", f"touch {d}/started", "a.apk", "t.apk"]
                           + given.split(), capture_output=True, text=True)
        said = r.stderr.strip().splitlines()[-1] if r.stderr.strip() else ""
        return [p for p, bad in [(f"exit {r.returncode}, expected 2", r.returncode != 2), (f"said {said!r}", words not in said),
                                 ("a process was started", os.path.exists(f"{d}/started"))] if bad]


def check_no_launcher():
    """--workers whose first processes cannot be started: exit 1 and a report with the error, as for a later one."""
    with tempfile.TemporaryDirectory() as d:
        r = subprocess.run([sys.executable, os.path.join(HERE, "instrument.py"), "--apksim", f"{d}/missing", "a.apk", "t.apk",
                            "--workers", "2", "--xml", f"{d}/r.xml"], capture_output=True, text=True)
        xml = read(f"{d}/r.xml")
        return [p for p, bad in [(f"exit {r.returncode}, expected 1", r.returncode != 1),
                                 ("no (run) entry with the error in the XML", "incomplete (workers)" not in xml or "No such file" not in xml)] if bad]


def check_shares():
    """--workers --shards N --shard I on machines with different --workers (and --recycle-tests): each test is in exactly
    one share, whatever the options; and --group-size 1 means units of one test."""
    sys.path.insert(0, HERE)
    import instrument, workers
    rnd, problems = random.Random(1), []
    tests = [(f"p.C{c}", f"m{m}") for c in range(40) for m in range(rnd.choice((1, 3, 12, 60)))]
    measured = {t: rnd.expovariate(2) for t in tests if rnd.random() < 0.9}
    for options in ("", "--group-size 7", "--group-size 1", "--isolate-classes C1", "--group-seconds 3"):
        for timings in ({}, measured):
            if "seconds" in options and not timings:
                continue
            for shards in (1, 2, 5):
                got = []
                for i in range(shards):
                    p = argparse.ArgumentParser()
                    for o in ("--workers", "--shards", "--group-size", "--recycle-tests", "--retry-isolated"):
                        p.add_argument(o, type=int, default=None if o == "--group-size" else 0)
                    for o in ("--group-seconds", "--recycle-seconds"):
                        p.add_argument(o, type=float, default=0)
                    p.add_argument("--isolate-classes", action="append", default=[])
                    p.set_defaults(shard=i, isolate=False, replay_worker=None, e=[])
                    argv = f"--workers {(4, 6, 1, 32, 2)[i]} --shards {shards} --recycle-tests {(0, 5, 100, 0, 3)[i]} {options}".split()
                    a = p.parse_args(argv)
                    workers.check(p, a, argv)
                    with contextlib.redirect_stderr(io.StringIO()):
                        units = workers.plan(instrument, tests, timings, a, [re.compile(rx) for rx in a.isolate_classes])
                    got += [t for u in units for t in u.tests]
                    if options == "--group-size 1" and any(len(u.tests) > 1 for u in units):
                        problems.append("--group-size 1 gave a unit of several tests")
                if sorted(got) != sorted(tests):
                    problems.append(f"{shards} shards, {'timed' if timings else 'no timings'}, {options or 'no options'}: {len(got)} "
                                    f"tests given out, {len(set(got))} of the suite's {len(tests)}")
    return problems


def interrupt_pool(p, d):
    """Interrupt only with both slots occupied, the hung test's child and a spare waiting on stdin."""
    deadline = time.monotonic() + 120
    while True:
        held = read(os.path.join(d, "held")).split()
        hung = read(os.path.join(d, "pids")).split()
        pooled = read(os.path.join(d, "pooled")).split()
        active = False
        if (len(held) == 1 and len(hung) == 2 and len(set(held + hung)) == 3
                and held[0] in pooled and hung[0] in pooled):
            m0, m1, child = map(int, held + hung)
            with contextlib.suppress(ProcessLookupError):
                active = os.getpgid(m0) == m0 and os.getpgid(m1) == os.getpgid(child) == m1
        with open(os.path.join(d, "waiting"), "a") as f:
            try:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                spare = False
            except BlockingIOError:
                spare = True
        if p.poll() is not None or time.monotonic() >= deadline:
            why = "runner exited" if p.returncode is not None else "timed out after 120 s"
            return (f"{why} before SIGINT: m0={held}, m1 and child={hung}, active={active}, "
                    f"pooled={len(pooled)}/6, spare waiting={spare}")
        # Count the initial pool (twice -j) and both replacements, so cleanup checks all six.
        if active and spare and len(set(pooled)) == 6:
            p.send_signal(signal.SIGINT)
            return None
        time.sleep(0.02)


def check_retry_bundles(d, values):
    root = Path(d, "bundles")
    problems = []
    index = {t["test"]: t for t in json.loads(read(root / "index.json") or '{"tests":[]}')["tests"]}
    if not (root / ".apksim-instrument").exists():
        problems.append("bundle directory cannot be reused after retries")
    for m, kept in (("m0", 2), ("m1", None), ("m2", 1), ("m3", 3), ("m4", 2)):
        test = "p.C000#" + m
        bundle = movie_stem(root, "p.C000", m)
        if kept is None:
            if bundle.exists() or test in index or "apksim.bundle" in values.get(test, {}):
                problems.append(f"kept a stale bundle for {test} after a pass")
            continue
        entry = index.get(test, {})
        files = entry.get("files", {})
        if not values.get(test, {}).get("apksim.bundle") or entry.get("attempt") != (2 if m == "m0" else 3):
            problems.append(f"wrong retry links or attempt for {test}")
        for key in ("failure", "screen", "log", "threads", "ui_tree"):
            suffix = "\n  capture complete\n" if key == "failure" else ""
            if key not in files or read(root / files[key]) != f"{m} attempt {kept}" + suffix:
                problems.append(f"lost {key} from attempt {kept} of {test}")
        if m in ("m2", "m4"):
            process = read(root / files["process"]) if "process" in files else ""
            if "died during retry" not in process or "earlier attempt" not in process:
                problems.append(f"missing final crash report or capture history for {test}")
    return problems


def check_movies(sc, d, values):
    problems = []
    movies = Path(d, "movies")
    expected = {"m0": "100", "m3": None, "m4": None} if sc == "art-movie-links" else (
        {"m2": "3"} if sc.endswith("failed") else {"m0": "1", "m1": "3", "m2": "3"})
    starts = {t: v.get("apksim.recording.startEpochMs") for t, v in values.items() if "apksim.recording" in v}
    if starts != {"p.C000#" + m: start for m, start in expected.items()}:
        problems.append(f"unexpected movies or start times {starts}")
    index = json.loads(read(Path(d, "bundles", "index.json")) or '{"tests":[]}')
    linked = {entry["test"] for entry in index["tests"] if "recording" in entry["files"]}
    wanted = expected if sc == "art-movie-links" else {"m2"}
    if linked != {"p.C000#" + m for m in wanted}:
        problems.append(f"wrong movies in bundle index {linked}")
    if sc != "art-movie-links":
        for m in ("m0", "m1", "m2", "m3"):
            stem = movie_stem(movies, "p.C000", m)
            if read(stem.with_suffix(".avi")) != expected.get(m, "") or stem.with_suffix(".json").exists() != (m in expected):
                problems.append(f"wrong movie or sidecar for {m}")
        stem = movie_stem(movies, "p.C000", "m4")
        if not stem.with_suffix(".avi").is_symlink() or not stem.with_suffix(".json").is_file():
            problems.append("removed a linked retry file")
        bundle = movie_stem(Path(d, "bundles"), "p.C000", "m1")
        if bundle.exists() or read(bundle.with_suffix(".avi")) != "untouched":
            problems.append("wrong cleanup in the bundle directory")
        if read(movie_stem(movies, "p.C000", "m1") / "keep") != "untouched":
            problems.append("removed unrelated files in the movie directory")
    return problems


def run_scenario(item):
    sc, (status, processes, entries, failed) = item
    with tempfile.TemporaryDirectory() as d:
        xml = os.path.join(d, "junit.xml")
        env = dict(os.environ, CHECK_SCENARIO=sc, CHECK_DIR=d, CHECK_BUSY=os.path.join(d, "busy"))
        env.pop("APKSIM_JOBS", None)
        if sc in JOBS:
            env.update(APKSIM_JOBS=str(JOBS[sc]), APKSIM_JOBS_DIR=os.path.join(d, "jobs"))
        if sc in INTERRUPT_WHEN:
            env["INSTRUMENT_CHECK_SPAWN_DELAY"] = "1.5"
        if sc == "interrupt-docker-cleanup":
            env["INSTRUMENT_CHECK_CLEANUP_DELAY"] = "2"
        launcher = f"{sys.executable} {os.path.abspath(sys.argv[0])} --fake"
        if "docker" in sc or sc.startswith(("cidfile", "prepare-container")):  # (pool-docker too)
            os.makedirs(os.path.join(d, "bin"))
            docker = os.path.join(d, "bin", "docker")
            with open(docker, "w") as f:
                f.write(f'#!/bin/sh\nexec "{sys.executable}" "{os.path.abspath(sys.argv[0])}" --fake-docker "$@"\n')
            os.chmod(docker, 0o755)
            launcher = f"{docker} run --rm -v {d}:/work apksim:check"
            if sc == "exec-docker":
                launcher = f"{docker} exec check"
            if sc.startswith("cidfile"):
                launcher = f"{docker} run --cidfile {d}/user.cid --rm -v {d}:/work apksim:check"
            if sc == "prepare-container-volume":
                launcher = f"{docker} run --rm -v cache:/opt/apksim/work/cache/classes apksim:check"
        if sc == "workers-start-fails":  # (a launcher that the stand-in can remove)
            with open(os.path.join(d, "launcher"), "w") as f:
                f.write(f'#!/bin/sh\nexec {launcher} "$@"\n')
            os.chmod(f.name, 0o755)
            launcher = f.name
        start = time.time()
        xargs = extra_args(sc, d)
        cmd = ((["/bin/sh", "-c", 'ulimit -n 128; exec "$@"', "sh"] if sc.endswith("descriptors") else [])
               + [sys.executable] + (["-c", MISSED_SIGNAL] if sc.endswith("-missed") else [])
               + [os.path.join(HERE, "instrument.py"), "--apksim", launcher,
                "app.apk", "test.apk", "--xml", xml, "-e", "other", "kept"]
               + (["--shards", str(SHARDS[sc])] if sc in SHARDS else []) + xargs)
        other, others = None, []
        if sc == "jobs-workers-board":
            gate = capacity.Gate(4, folder=os.path.join(d, "jobs"))
            others = [gate.take() for _ in range(3)]
        if sc == "jobs-workers-no-place":
            pool = capacity.Gate(2, folder=os.path.join(d, "jobs", "pool"))
            others = [pool.take() for _ in range(2)]
        if sc.startswith("jobs-two"):
            os.makedirs(os.path.join(d, "other"))
            other = subprocess.Popen([os.path.join(d, "other.xml") if w == xml else w for w in cmd],
                                     env=dict(env, CHECK_DIR=os.path.join(d, "other")), stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
        p = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        problem = None
        if sc == "interrupt-pool":
            problem = interrupt_pool(p, d)
        elif sc.startswith("interrupt") or sc == "workers-interrupt":
            ready = INTERRUPT_WHEN.get(sc, lambda d: os.path.exists(os.path.join(d, "pids")))
            while p.poll() is None and not ready(d) and time.time() - start < 120:
                time.sleep(0.02)
            first, second = INTERRUPT_AFTER.get(sc, (0.3, None))
            time.sleep(first)
            if sc.endswith("-missed"):
                open(os.path.join(d, "interrupt"), "w").close()
            else:
                p.send_signal(signal.SIGINT)
            if second is not None:
                time.sleep(second)
                if p.poll() is None:
                    p.send_signal(signal.SIGINT)
        if sc == "jobs-workers-board":
            while p.poll() is None and not read(os.path.join(d, "workers")) and time.time() - start < 120:
                time.sleep(0.02)
            time.sleep(0.5)
            for slot in others:
                slot.release()
        try:
            if not problem:
                out, err = p.communicate(timeout=240)
        except subprocess.TimeoutExpired:  # (a hang that was not killed: end what it left, and say so)
            problem = ("runner timed out 240 s after SIGINT with both slots occupied and a spare"
                       if sc == "interrupt-pool" else "runner timed out after 240 s")
        if problem:
            p.kill()
            groups = read(os.path.join(d, "pids")).split()
            if sc == "interrupt-pool":
                # Either test could have started cold. Only the first hang PID leads a group (m1's child shares it).
                groups = groups[:1] + read(os.path.join(d, "held")).split() + read(os.path.join(d, "pooled")).split()
            for n in dict.fromkeys(groups):
                try:
                    os.killpg(int(n), signal.SIGKILL)
                except OSError:
                    pass
            try:
                out, err = p.communicate(timeout=5 if sc == "interrupt-pool" else None)
            except subprocess.TimeoutExpired:
                problem += ", output pipes still open 5 s after cleanup"
                out = err = ""
        r = subprocess.CompletedProcess(p.args, p.returncode, out, err)
        took = time.time() - start
        for slot in others:
            slot.release()
        other = other.wait(60) if other else 0
        calls = read(os.path.join(d, "calls")).split()
        skipped = sorted(f"{c.get('classname')}#{c.get('name')}" for c in ET.parse(xml).iter("testcase")
                         if c.find("skipped") is not None) if os.path.exists(xml) else []
        cases = [(c.get("classname"), c.get("name"), c.find("failure") is not None,
                  (c.find("failure").text or "") if c.find("failure") is not None else "")
                 for c in ET.parse(xml).iter("testcase")] if os.path.exists(xml) else []
        texts = {f"{c}#{m}": t for c, m, _, t in cases}
        held = capacity.Gate(9, folder=os.path.join(d, "jobs")).usage()[::2] if sc in JOBS else ()
        props = {f"{c.get('classname')}#{c.get('name')}": {q.get("name") for q in c.iter("property")}
                 for c in ET.parse(xml).iter("testcase")} if os.path.exists(xml) else {}
        values = {f"{c.get('classname')}#{c.get('name')}": {q.get("name"): q.get("value") for q in c.iter("property")}
                  for c in ET.parse(xml).iter("testcase")} if os.path.exists(xml) else {}
        run = {q.get("name"): q.get("value") for q in ET.parse(xml).getroot().findall("properties/property")} if os.path.exists(xml) else {}
        cases = [(c, m, f) for c, m, f, _ in cases]
        got_failed = sorted(f"{c}#{m}" for c, m, f in cases if f)
        if failed == ["*"] and len(got_failed) == 1 and not got_failed[0].startswith("("):
            failed = got_failed  # (one test, whichever)
        hung = ([t for t in ("p.C000#m1", "p.C000#m0", "(run)#incomplete") if t in failed]
                if sc.startswith(("hang", "cidfile-hang", "workers-hang")) else [])
        # (A client that ends at the SIGQUIT passes on no thread dump.)
        wanted = TIMED_OUT if "client-exits" not in sc else [w for w in TIMED_OUT if "java:" not in w]
        if "ahead" in sc:
            wanted = [w.replace("p.C000.m1", "p.C000.m0") for w in wanted]
        elif sc == "hang-long-stack":
            wanted = TIMED_OUT[:2] + LONG_STACK
        elif sc == "hang-long-frame":
            wanted = TIMED_OUT[:2] + LONG_STACK[:2]
        elif sc == "hang-long-frame-log":
            wanted = TIMED_OUT[:2] + LONG_STACK[:2] + ["[apksim] a short line after the stack\n"]
        elif sc == "hang-deep-cause":
            wanted = TIMED_OUT[:1] + DEEP_CAUSE
        elif sc == "hang-long-frame-cause":
            wanted = TIMED_OUT[:1] + DEEP_CAUSE + ["\tat p.Waiter.wrap(Waiter.java:7)\n",
                                                   "[apksim] a short line after the stack\n"]
        elif sc == "hang-long-message":
            wanted = TIMED_OUT[:2] + [LONG_MESSAGE + "\tat p.Waiter.stuckHere(Waiter.java:7)\n",
                                      "more lines of this stack]"]
        elif sc == "hang-long-chars":
            wanted = TIMED_OUT[:1] + ["more lines of this stack]"]
        missing = [w for t in hung for w in (wanted if t != "(run)#incomplete" else wanted[:1]) if w not in texts.get(t, "")]
        hang_pids = [int(n) for n in read(os.path.join(d, "pids")).split()]
        pooled = [int(n) for n in read(os.path.join(d, "pooled")).split()]
        unused = read(os.path.join(d, "pool-unused")).split()
        isolated = "--isolate" in xargs and ("off" not in xargs or sc == "prepare-off")
        prepared = read(os.path.join(d, "prepared")).split()
        workers = [int(n) for n in read(os.path.join(d, "workers")).split()]
        if sc == "interrupt-pool":
            workers.extend(int(n) for n in read(os.path.join(d, "held")).split())
        pids = dict.fromkeys(hang_pids + pooled + workers)  # every process once, used or not
        alive = [n for n in pids if still_alive(n)]
        for n in alive:  # (a failure: end them, here only)
            try:
                os.kill(n, signal.SIGKILL)
            except OSError:
                pass
        bundle = os.path.join(d, "bundles", "p.C000")
        process_txt = [os.path.join(bundle, b, "process.txt") for b in (os.listdir(bundle) if os.path.isdir(bundle) else [])]
        names = [(c, m) for c, m, _ in cases]
        longest = max([int(n) for n in calls[1::2]] + [0])
        ran_log = os.path.join(d, "ran")
        ran = open(ran_log).read().splitlines() if os.path.exists(ran_log) else []
        expected_order = None
        if sc.startswith("balanced-isolate") and ran:
            tm = {(c, m): float(t) for c, m, t in re.findall(r'classname="([^"]+)" name="([^"]+)" time="([^"]+)"', open(os.path.join(d, "timings.xml")).read())}
            got = [tuple(x.split("#")) for x in ran]
            srt = sorted(got, key=lambda t: -tm[t])  # longest first
            suite = sorted(got)
            if sc.endswith("longest"):
                expected_order = srt
            elif sc.endswith("suite"):
                expected_order = suite
            else:  # the default: alternately the longest and the shortest
                expected_order, lo, hi = [], 0, len(srt) - 1
                while lo <= hi:
                    expected_order.append(srt[lo]); lo += 1
                    if lo <= hi:
                        expected_order.append(srt[hi]); hi -= 1
            expected_order = ["#".join(t) for t in expected_order]
        client = "docker" in sc or sc.startswith(("cidfile", "prepare-container"))
        started = bool(run) or bool(ran) and "interrupt" not in sc  # (a stopped run has no report)
        spent = [float(v["apksim.cpu_seconds"]) for v in values.values() if "apksim.cpu_seconds" in v]
        total = float(run.get("apksim.run.cpu_seconds", 0))
        # Every process: those that were given tests or the listing, pooled ones closed unused, one that died waiting.
        # (--affected-by lists the suite in a process of its own, before any worker's.)
        whole = len(read(os.path.join(d, "workers")).split()) + sc.endswith("workers-affected") if sc in WORKERS else len(calls) // 2 + len(unused) + sc.startswith(("pool-dies-waiting", "pool-hangs-waiting"))
        whole += prepared.count("fill") + (sc.startswith("prepare") and ("-old" in sc or sc.endswith("-slow")))  # (a fill of its own; one refused, or killed)
        burns = {"account": 6 * BURNT, "account-reap": 9 * 2 * BURNT, "workers-account": 11 * BURNT}.get(sc)
        problems = [p for p, bad in [
            ("nothing about what bounded the run", started and ("what bounded this run:\n  slots " not in r.stderr or not run)),
            ("accounting failed", "could not say what bounded" in r.stderr),
            (f"{run.get('apksim.run.processes')} processes accounted for, not {whole}", started
             and run.get("apksim.run.processes") != str(whole)),
            (f"{run.get('apksim.run.processes_not_counted')} processes without a CPU time", "apksim.run.processes_not_counted" in run),
            ("no CPU or memory of the run", started and not client
             and not {"apksim.run.cpu_seconds", "apksim.run.peak_rss_mb", "apksim.run.together_mb_max"} <= set(run)),
            ("a docker client's CPU or memory", client and ({k for v in values.values() for k in v} | set(run))
             & {"apksim.cpu_seconds", "apksim.peak_rss_mb", "apksim.run.cpu_seconds", "apksim.run.cores_busy", "apksim.run.peak_rss_mb"}),
            (f"the tests' CPU ({sum(spent):.2f} s) is more than the run's ({total:.2f} s)", bool(run) and sum(spent) > total + 0.01 * len(spent)),
            (f"{total:.2f} CPU-s in all, {sum(spent):.2f} of them the tests', for {burns or 0:.1f} burnt", burns is not None
             # (On an overloaded machine --reap-early ends a teardown still burning: less than all of it is right then.)
             and not ((0 if "was killed" in r.stderr else burns) <= sum(spent) <= total + 0.01 * len(spent) < 1.7 * burns)),
            ("a peak of memory missing, or on the wrong test", sc.startswith("account")
             and not (all("apksim.peak_rss_mb" in v for v in values.values()) and
                      float(values["p.C001#m2"]["apksim.peak_rss_mb"]) > 90 > float(values["p.C000#m2"]["apksim.peak_rss_mb"]))),
            (f"a limit named for a run this short: {run.get('apksim.run.limit')}", "apksim.run.limit" in run
             and float(run["apksim.run.wall_seconds"]) < 10),  # (an overloaded machine can make it a long one)
            (problem, bool(problem)),
            (f"exit {r.returncode}, expected {status}", r.returncode != status),
            ("wrote XML despite the interrupt", sc == "interrupt-pool" and os.path.exists(xml)),
            (f"{len(calls) // 2} processes, expected {processes}", processes is not None and len(calls) // 2 not in (processes if isinstance(processes, (tuple, range)) else (processes,))),
            (f"{len(cases)} entries, expected {entries}", entries is not None and len(cases) != entries),
            ("an entry twice", len(set(names)) != len(names)),
            ("a test run twice", len(set(ran)) != len(ran)),
            (f"ran {ran}, expected the 5 s test first", sc == "balanced-isolate" and not ran[0].startswith("p.C002#")),
            (f"ran {ran}, expected {expected_order}", bool(expected_order) and ran != expected_order),
            (f"failed {got_failed}, expected {failed}", failed is not None and got_failed != sorted(failed)),
            (f"an argument of {longest} bytes", longest > 100_000),
            (f"the failure text lacks {missing}", bool(missing)),
            ("the stderr tail before the thread dump's JUnit threads", sc == "hang-long-stack" and not missing
             and texts["p.C000#m1"].find("at p.C000.m1(") > texts["p.C000#m1"].find("listener waited here")),
            ("the first thread's text over 30,000 characters", sc == "hang-long-chars"
             and len(texts["p.C000#m1"].split("\n\nthe end of the process")[0]) > 31_000),
            (f"processes left running: {alive}", bool(alive)),
            ("no process that hung", sc.startswith(("hang", "interrupt", "docker", "cidfile-hang")) and not hang_pids),
            ("no container ID in the user's --cidfile", sc.startswith("cidfile")
             and not read(os.path.join(d, "user.cid")).strip().isdigit()),
            ("not ended by docker rm -f", ("docker" in sc and not sc.startswith(("pool-docker", "workers-docker", "exec-docker")) or sc == "cidfile-hang") and not os.path.exists(os.path.join(d, "docker-kills"))),
            ("no process.txt saying it timed out", sc == "hang" and not any(
                "timed out after 2 s" in open(f).read() for f in process_txt if os.path.exists(f))),
            ("p.Empty's warning " + ("printed though kept" if sc.endswith("-keep") else "missing"),
             sc.startswith("init-error") and sc != "init-error-incomplete-balanced"  # (that one stops at the listing)
             and ("leaving out p.Empty#initializationError" in r.stderr) == sc.endswith("-keep")),
            ("no word that no test matches the -e class", sc.startswith("unmatched") and "no test matches -e class p.C000 -e notClass p.C000" not in r.stderr),
            ("an entry for p.Empty", sc.startswith("init-error") and not sc.endswith("isolate-keep")
             and any(c == "p.Empty" for c, _ in names)),
            ("start-up and exit seconds missing", sc == "isolate-phases" and any(
                {"apksim.startup_seconds", "apksim.exit_seconds"} - v for v in props.values())),
            (f"skipped {skipped}, expected the 4 @Ignore'd tests", sc.startswith("isolate-ignored")
             and skipped != (["p.C002#m0", "p.C002#m2"] if sc.endswith("-sharded-group")
                             else sorted(f"{c}#{m}" for c, m in IGNORED_TESTS[sc]))),
            ("an @Ignore'd test given a process", sc == "isolate-ignored"
             and os.path.exists(os.path.join(d, "ignored-ran"))),
            ("no process for each @Ignore'd test", sc == "isolate-ignored-run"
             and len(read(os.path.join(d, "ignored-ran")).split()) != 4),
            ("expected exit marks once per process", sc in ("isolate-phases", "reap-early-hang")
             and r.stderr.count("fixture teardown") != 9),
            ("no teardown that hung", sc == "reap-early-hang" and len(hang_pids) < 18),
            (f"took {took:.0f} s", took > 240),  # (what hangs does so for 300 s or for ever; an overloaded machine is slow)
            ("a pooled process with --prewarm off", sc == "pool-off" and bool(pooled)),
            (f"{len(pooled) - len(unused)} pooled processes given a test, expected one a test",
             isolated and not sc.startswith(("interrupt", "pool-dies-waiting", "pool-hangs-waiting", "init-error-incomplete"))
             and len(pooled) - len(unused) != max(0, len(calls) // 2 - 1 - (1 if sc.startswith("group-retry") or sc == "group-dies-rest" else 2 if sc == "group-ahead-dies" else 0))),  # (a retry starts cold)
            (f"group sizes {[(t, v.get('apksim.group_tests')) for t, v in sorted(values.items())]}", sc in ("group", "group-seconds", "group-alone")
             and any(v.get("apksim.group_tests") != (None if t.endswith("#m2") or (sc == "group-alone" and "C001" in t) else "2")
                     for t, v in values.items())),
            ("CPU seconds missing", sc.startswith("group") and any("apksim.cpu_seconds" not in v for t, v in values.items()
                                                                   if not t.startswith("(run)"))),
            (f"retry marks {[(t, v) for t, v in sorted(values.items()) if 'apksim.retried' in v]}", sc.startswith("group")
             and {t: (v.get("apksim.retried"), v.get("apksim.shared_failure")) for t, v in values.items() if "apksim.retried" in v}
             != ({"p.C001#m1": ("1", "java.lang.AssertionError: a neighbour's state")} if sc in ("group-retry", "group-retry-fails")
                 else {"p.C000#m1": ("1", "apksim exited (134) while this test was running:")} if sc == "group-retry-dies" else {})),
            ("the retried test did not fail in a shared process first", sc in ("group-retry", "group-retry-fails")
             and read(os.path.join(d, "failed-shared")).split() != ["p.C001#m1"]),
            ("the second failure is not the one reported", sc == "group-retry-fails"
             and (read(os.path.join(d, "failed-alone")).split() != ["p.C001#m1"] or values["p.C001#m1"].get("apksim.group_tests"))),
            ("a group's other test lost its result", sc in ("group-retry-dies", "group-dies") and ("p.C000", "m0", False) not in cases),
            ("the test that never started has no passing entry of its own", sc == "group-dies-rest"
             and (("p.C000", "m2", False) not in cases or values["p.C000#m2"].get("apksim.group_tests")
                  or ran.count("p.C000#m2") != 1)),
            ("the failure does not say the process died", sc.startswith("group-dies")
             and "apksim exited (134) while this test was running" not in texts.get("p.C000#m1", "")),
            ("the failure does not say the process died in that test", sc.endswith("ahead-dies")
             and not all("apksim exited (134)" + (" while this test was running" if "isolate" not in sc else "") in texts.get(t, "") for t in failed)),
            (f"caches filled by {prepared}, expected {PREPARED.get(sc, 'none')}", sc.startswith("prepare")
             and prepared != ([PREPARED[sc]] if sc in PREPARED else [])),
            ("what --prepare did is " + ("said" if "first run of these APKs" in r.stderr else "not said"), sc.startswith("prepare")
             and ("first run of these APKs here: 12 classes" in r.stderr) != (sc in PREPARED and not sc.endswith(("-filled", "-stopped", "-slow")))),
            # The fill is a turn before the tests: after it the first one starts, and the floor counts it.
            (f"a fill of {BURNT} CPU-s: {total:.2f} in the run, first test after {run.get('apksim.run.first_test_seconds')} s, "
             f"floor {run.get('apksim.run.floor_seconds')} s", sc in FILL_COSTS and bool(run) and not (
                 total >= BURNT and float(run["apksim.run.first_test_seconds"]) >= BURNT
                 and float(run["apksim.run.floor_seconds"]) >= BURNT + float(run["apksim.run.longest_test_seconds"]))),
            (f"a stuck fill is said: {r.stderr[-200:]}", sc.startswith("prepare") and sc.endswith("-stopped") and "caches stopped, the rest is" not in r.stderr),
            (f"{r.stderr.count('empty class cache')} words on the containers' empty cache", sc.startswith("prepare")
             and r.stderr.count("empty class cache") != (sc == "prepare-container")),
            ("no pooled process", isolated and sc != "init-error-incomplete-isolate" and not pooled),
            (f"{len(unused)} pooled processes closed unused, expected 6", sc == "init-error-only-isolate" and len(unused) != 6),
            ("the failure text lacks the dying process's stderr", sc == "pool-dies-waiting"
             and not any("dies while waiting for its test" in t for t in texts.values())),
            ("the other run failed", other != 0),
            (f"{most_busy(os.path.join(d, 'busy'))} processes busy at once, expected {JOBS.get(sc)}", sc in JOBS
             # (How many of the booted ahead get a slot is a matter of time.)
             and not (1 if sc in ("jobs-workers-ahead", "jobs-two-worker-runs", "jobs-workers-board") else JOBS[sc]) <= most_busy(os.path.join(d, "busy")) <= JOBS[sc]),
            (f"slots left held: {held}", any(held)),
            (f"waited {run.get('apksim.run.slot_seconds_waiting')} slot-seconds for APKSIM_JOBS={run.get('apksim.run.jobs')}", bool(run) and
             (float(run.get("apksim.run.slot_seconds_waiting", -1)) < WAITS.get(sc, 0) or run.get("apksim.run.jobs") != str(JOBS[sc])
              if sc in JOBS else "apksim.run.jobs" in run)),
            (f"waited {run.get('apksim.run.slot_seconds_waiting')} slot-seconds before there were units", sc == "jobs-workers-board"
             and float(run.get("apksim.run.slot_seconds_waiting", 9)) > 0.05),
            (f"{run.get('apksim.run.slots')} slots: busy, idle and waiting are not the run's time", bool(run)
             and sum(float(run.get(f"apksim.run.slot_seconds_{k}", 0)) for k in ("busy", "idle", "waiting"))
             > int(run["apksim.run.slots"]) * float(run["apksim.run.wall_seconds"]) + 0.05 * len(calls)),
            (f"{len(calls) // 2} processes, not the number printed", sc == "auto-shards"
             and not re.search(rf"^\d.* cores?\b.*: {len(calls) // 2} shards?$", err, re.M)),
            ("not as many workers as printed", sc == "auto-workers" and not re.search(
                rf"^\d.* cores?\b.*: {len(read(os.path.join(d, 'workers')).split())} workers?(, at most \d+ booted ahead)?$", err, re.M)),
            ("the number of processes not printed", sc == "auto-isolate"
             and not re.search(r"^\d.* cores?\b.*: \d+ process(es)? at a time, \d+ booted ahead$", err, re.M)),
            ("not sized for the container engine's machine", sc == "pool-docker-auto"
             and "5 cores, 11 GB (the container engine's): 3 processes at a time, 6 booted ahead\n" not in err),
            ("the failure text lacks the timeout", sc == "pool-hangs-waiting"
             and not any("timed out after 2 s" in t for t in texts.values())),
        ] if bad]
        if sc.startswith("art-bundle"):
            problems += check_retry_bundles(d, values)
        if sc.startswith("art-movie"):
            problems += check_movies(sc, d, values)
        if sc in WORKERS:
            problems += check_workers(sc, d, texts, values, r.stderr)
            problems += check_workers_account(sc, xargs, values, run, r.stderr) if run else []
        return sc, problems, r.stdout.strip(), r.stderr[-3000:]


def manifest(package):
    """A binary AndroidManifest.xml: <manifest package="...">, and nothing in it."""
    words = [w.encode("utf-16le") for w in ("manifest", "package", package)]
    blob, offsets = b"", []
    for w in words:
        offsets.append(len(blob))
        blob += struct.pack("<H", len(w) // 2) + w + b"\0\0"
    blob += b"\0" * (-len(blob) % 4)
    strings = struct.pack("<HHIIIIII", 1, 28, 40 + len(blob), 3, 0, 0, 40, 0) + struct.pack("<3I", *offsets) + blob
    element = struct.pack("<HHIIIiiHHHHHH", 0x0102, 16, 56, 1, 0xFFFFFFFF, -1, 0, 20, 20, 1, 0, 0, 0) \
        + struct.pack("<iiiHBBI", -1, 1, 2, 8, 0, 3, 2)
    return struct.pack("<HHI", 3, 8, 8 + len(strings) + len(element)) + strings + element


def check_ahead_lines():
    """What instrument.py reads in INSTRUMENTATION_APKSIM_AHEAD lines that a run of the stand-in does not print."""
    sys.path.insert(0, HERE)
    import instrument
    start, over = "INSTRUMENTATION_APKSIM_AHEAD: p.C\tm[a ]\n", "half a line, INSTRUMENTATION_APKSIM_AHEAD:\n"
    spaced = "INSTRUMENTATION_APKSIM_AHEAD: p.C\tm \n"
    return [f"{what}: {got}" for what, got, want in (
        ("a name that ends in a space", instrument.parse_run(spaced)[1], ("p.C", "m ")),
        ("a line without a method", instrument.parse_run("INSTRUMENTATION_APKSIM_AHEAD: p.C\t\n")[1], None),
        ("a run that ends, the setup's end missed", instrument.parse_run(start + over + "INSTRUMENTATION_CODE: -1\n")[1], None),
    ) if got != want]


def check_remembered():
    """Remembered times (suitetimes.py): a suite run again and again, C002's tests the long ones, listed last."""
    out = []
    line = "balanced by this suite's last times (--timings off: in the suite's order)\n"
    with tempfile.TemporaryDirectory() as d:
        apks = [os.path.join(d, n) for n in ("app.apk", "test.apk")]
        for apk, package in zip(apks, ("p.app", "p.app.test")):
            with zipfile.ZipFile(apk, "w") as z:
                z.writestr("AndroidManifest.xml", manifest(package))
        here, count = os.path.join(d, "times"), [0]
        kept = suitetimes.Suite(here, "p.app", "p.app.test")

        # instrument.py, saying what it tells accounting.py of the next run (check_limits checks the line that makes of it).
        spy = ("import sys; sys.path.insert(0, sys.argv.pop(1)); import accounting, instrument; was = accounting.Account.report\n"
               "def report(*a, **k):\n    print('promised:', k['kept'], file=sys.stderr)\n    return was(*a, **k)\n"
               "accounting.Account.report = report; sys.exit(instrument.main())")

        def run(what, *args, times=here, sc="remember", planned=False, status=0, promised=None):
            """One run: the tests in the order they ran, each process's on a line of its own in `calls`. [planned]: whether
            the last times are to plan it. [promised]: whether it may say that they plan the next."""
            count[0] += 1
            state = os.path.join(d, str(count[0]))
            os.mkdir(state)
            xml = os.path.join(state, "out.xml")
            env = dict(os.environ, CHECK_SCENARIO=sc, CHECK_DIR=state, APKSIM_TIMINGS=times)
            env.pop("APKSIM_JOBS", None)
            r = subprocess.run([sys.executable, "-c", spy, HERE, "--apksim",
                                f"{sys.executable} {os.path.abspath(sys.argv[0])} --fake", *apks, "--xml", xml, *args],
                               env=env, cwd=d, capture_output=True, text=True, timeout=240)
            if r.returncode != status or "Traceback" in r.stderr:
                out.append(f"{what}: exit {r.returncode}: {r.stderr[-600:]}")
            if promised is not None and f"promised: {promised}\n" not in r.stderr:
                out.append(f"{what}: should {'' if promised else 'not '}say that the next run is planned by its times")
            if r.stderr.count(line) != planned or ('"apksim.run.timings" value="remembered"' in read(xml)) != planned:
                out.append(f"{what}: {'not ' if planned else ''}planned by the last times: {r.stderr[:600]}")
            return read(os.path.join(state, "ran")).split(), read(os.path.join(state, "calls")).splitlines()

        def check(what, got, want):
            if got != want:
                out.append(f"{what}: {got}, expected {want}")

        suite = [f"p.C00{c}#m{m}" for c in range(3) for m in range(3)]
        first = ["p.C002"] * 3
        classes = lambda tests: [t.split("#")[0] for t in tests]
        one = ("--workers", "1")
        check("the first run", run("the first run", *one, promised=True)[0], suite)
        check("tests remembered", sorted("#".join(t) for t in kept.read()), suite)
        check("the second run starts with", classes(run("the second run", *one, planned=True)[0])[:3], first)
        was = read(kept.path)
        run("movie", *one, "--record", "all", "--record-dir", os.path.join(d, "movies"), planned=True, promised=False)
        check("a recording keeps the old times", read(kept.path), was)
        check("--timings off", run("--timings off", *one, "--timings", "off", promised=False)[0], suite)
        with open(os.path.join(d, "empty.xml"), "w") as f:
            f.write("<testsuite/>")
        check("--timings with no times in it",
              run("--timings with no times in it", *one, "--timings", os.path.join(d, "empty.xml"), promised=False)[0], suite)
        was = read(kept.path)
        check("APKSIM_TIMINGS=off", run("APKSIM_TIMINGS=off", *one, times="off")[0], suite)
        check("the record after runs without", (read(kept.path), os.path.exists(os.path.join(d, "off"))), (was, False))
        check("--isolate", run("--isolate", "--isolate", "-j", "1")[0], suite)  # (it keeps them, and does not use them)
        known = kept.read()[("p.C002", "m0")]
        if not (0.15 < known["shared"][0] < 1.5 and 0.15 < known["alone"][0] < 1.5 and known["alone"][1] and known["alone"][2]):
            out.append(f"a test's own seconds, its CPU and memory: {known}")
        # What must be cut the same everywhere: a matrix's machines (one with times of its own, one without), hash shards.
        for how in (("--workers", "1"), ("--isolate", "-j", "1"), ("--isolate", "-j", "1", "--group-size", "2")):
            parts = [run(f"{how[0]} --shard {i}", *how, "--shards", "2", "--shard", str(i), times=t, promised=False)[0]
                     for i, t in enumerate((here, os.path.join(d, "other")))]
            check(f"{' '.join(how)} on two machines", sorted(parts[0] + parts[1]), suite)
        check("--shards 3", len(run("--shards 3", "--shards", "3")[1]), 3)  # (and no listing)
        run("one process")
        # A failed test's time is not kept, and few times known plan nothing.
        few = suitetimes.Suite(os.path.join(d, "few"), "p.app", "p.app.test")
        run("a failure", *one, "-e", "class", "p.C002", times=few.where, sc="remember-fails", status=1, promised=False)
        run("one test", "-e", "class", "p.C001#m0", times=os.path.join(d, "single"))
        check("one test in a process is alone", [sorted(v) for v in suitetimes.Suite(os.path.join(d, "single"), "p.app", "p.app.test")
                                                 .read().values()], [["alone", "day"]])
        check("a failed test's time", sorted(m for _, m in few.read()), ["m0", "m2"])
        check("with two times known", run("with two times known", *one, times=few.where)[0], suite)
        run("with every time known", *one, times=few.where, planned=True)
        run("-e log true", "-e", "log", "true", times=os.path.join(d, "listed"))
        check("a listing's times", os.path.exists(os.path.join(d, "listed")), False)
        # Records that are none, or not this suite's: a run as the first one, which then writes its own.
        good = json.loads(was)
        for name, text in (("cut short", was[:-40]), ("not JSON", "\x00\xff<xml/>"), ("a list", "[1, 2]"), ("deep", "[" * 100_000),
                           ("another's", json.dumps(dict(good, app="p.other"))), ("another format", json.dumps(dict(good, format=99))),
                           ("wrong kinds", json.dumps(dict(good, classes={"p.C000": 3}))),
                           ("wrong figures", json.dumps(dict(good, classes={c: {m: {"day": 1, "shared": [x, None, None]} for m, x in (
                               ("m0", "1"), ("m1", float("nan")), ("m2", -1), ("m3", 10 ** 400), ("m4", True))} for c in good["classes"]})))):
            with open(kept.path, "w", encoding="utf-8") as f:
                f.write(text)
            check(f"a record that is {name}", kept.read(), {})
            if name in ("cut short", "wrong figures"):
                check(f"a run with a record that is {name}", run(name, *one)[0], suite)
                check(f"the record after one that is {name}", len(kept.read()), 9)
        os.remove(kept.path)
        os.mkdir(kept.path)  # (nothing can be put in its place)
        check("a folder in the record's place", run("a folder in the record's place", *one)[0], suite)
        os.rmdir(kept.path)
        run("no state folder", *one, times=os.path.join(d, "none", "times"))
        check("a state folder made", os.path.exists(os.path.join(d, "none")), False)
        if os.geteuid():  # (root writes anywhere)
            os.mkdir(os.path.join(d, "closed"), 0o555)
            run("a folder that is read-only", *one, times=os.path.join(d, "closed"))

        # The record itself: runs that end together, figures measured again, what is dropped.
        many = suitetimes.Suite(os.path.join(d, "many"), "p.app", "p.app.test")
        adders = [subprocess.Popen([sys.executable, "-c", "import sys; sys.path.insert(0, sys.argv[1]); import suitetimes\n"
                                    "s = suitetimes.Suite(sys.argv[2], 'p.app', 'p.app.test')\n"
                                    "for i in range(10): s.add({('p.C' + sys.argv[3], f'm{i}'): ('shared', [1.0, None, None])})",
                                    HERE, many.where, str(n)]) for n in range(8)]
        check("eight runs at once", [p.wait(60) for p in adders], [0] * 8)
        check("their tests", len(many.read()), 80)
        made, mkdir = suitetimes.Suite(os.path.join(d, "made"), "p.app", "p.app.test"), os.mkdir
        os.mkdir = lambda path, *a: (mkdir(path, *a), mkdir(path, *a))  # (another run makes the folder just before this one)
        try:
            check("a folder made by another run meanwhile", made.add({("p.C0", "m0"): ("shared", [1.0, None, None])}), True)
        finally:
            os.mkdir = mkdir
        t = ("p.C0", "m0")
        many.add({t: ("shared", [2.0, 4.0, None])})
        many.add({t: ("alone", [9.0, None, 300.0])})
        check("a figure measured again", {k: v for k, v in many.read()[t].items() if k != "day"},
              {"shared": [1.5, 4.0, None], "alone": [9.0, None, 300.0]})
        today, foreign = int(time.time() // 86400), os.path.join(many.where, "notes.times.json")
        old = suitetimes.Suite(many.where, "p.gone", "p.gone.test")
        old.add({t: ("shared", [1.0, None, None])})
        for path in (foreign, old.path):
            open(path, "a").close()
            os.utime(path, (1, 1))
        open(os.path.join(many.where, ".times-killed"), "w").close()
        many.add({("p.New", "m"): ("shared", [1.0, None, None])}, today + suitetimes.FORGET_DAYS + 1)
        check("tests that ran lately", list(many.read()), [("p.New", "m")])
        check("files left", sorted(os.listdir(many.where)), sorted(["lock", "notes.times.json", os.path.basename(many.path)]))
        most, suitetimes.MOST_TESTS = suitetimes.MOST_TESTS, 2
        many.add({("p.New", f"n{i}"): ("shared", [1.0, None, None]) for i in range(2)}, today + suitetimes.FORGET_DAYS + 2)
        suitetimes.MOST_TESTS = most
        check("the tests that ran last", sorted(m for _, m in many.read()), ["n0", "n1"])
        with open(os.path.join(many.where, "lock")) as held:  # (by a run that was stopped)
            fcntl.flock(held, fcntl.LOCK_EX)
            wait, suitetimes.LOCK_SECONDS = suitetimes.LOCK_SECONDS, 0.1
            check("with the lock never free", many.add({t: ("shared", [1.0, None, None])}), False)
            suitetimes.LOCK_SECONDS = wait
    return out


class FakeMachine:
    """accounting.Machine for check_limits: [busy] of [cores] busy throughout, and what [stress] says happened."""
    def __init__(self, cores=12, busy=6.0, memory=24, stress=None):
        self.cores, self.busy, self.memory, self.end_stress = float(cores), busy, memory * 2 ** 30, stress or {}

    def cpu(self):
        return (1e9, None, None)

    def busy_cores(self, a, b):
        return self.busy

    def stress(self):
        return self.end_stress


def made_up(turns, slots, flag, machine, cpu, peak_mb=500, timings=False, containers=False, listing=3.0, lost=0, units=None, waits=(),
            **more):
    """accounting's report on a made-up run: [turns] as (start, end, longest test's seconds), each a process of five
    tests that used [cpu] CPU-s and held [peak_mb], after a listing of [listing] s."""
    account = accounting.Account()
    account.at, account.machine, account.containers = 0.0, machine, containers
    account.stress = {k: 0 for k in machine.end_stress}
    account.waits = list(waits)
    if listing:
        account.turns.append(accounting.Turn(0.0, listing, {("p.C", "listed"): [0.1, 0.2]}, True))
    for n, (start, end, longest) in enumerate(turns):
        short = (end - start - longest - 1) / 4
        tests = {("p.C%d" % n, "long"): [start + 0.5, start + 0.5 + longest]}
        tests.update({("p.C%d" % n, "m%d" % i): [start + 0.5 + longest + i * short, start + 0.5 + longest + (i + 1) * short]
                      for i in range(4)})
        account.turns.append(accounting.Turn(start, end, tests, False))
        q = accounting.Process(start)
        account.processes.append(q)
        q.reaped, q.ended = True, end
        if not containers and n >= lost:
            q.cpu, q.peak = cpu, peak_mb * 2 ** 20
    return account.report(slots, flag, timings, at=max(t[1] for t in turns), units=units, **more)


def check_limits():
    """The line that names the limit, on runs where it is known; and the readings of a Linux container's limits."""
    full = [(3.0 + 5 * k, 8.0 + 5 * k, 1.0) for k in range(8) for _ in range(4)]  # 4 slots full for 40 s: 160 slot-s
    shards = [(0.0, 12.0, 1.0), (0.0, 14.0, 1.0), (0.0, 13.0, 1.0), (0.0, 36.0, 1.0)]
    stay = [(3.0, 43.0, 1.0)] * 4  # four workers busy to the end; then three, out of work 20 s before the fourth
    uneven = [(3.0, 20.0, 1.0)] * 3 + [(3.0, 40.0, 10.0)]
    G = 2 ** 30
    problems = []
    for name, want, word, report in [
        ("full slots, full cores", "cpu", "11.0 of 12 cores", made_up(full, 4, "-j", FakeMachine(busy=11.0), 14)),
        ("full cores, most of it others'", "other-load", "3.0 of them", made_up(full, 4, "-j", FakeMachine(busy=11.0), 129 / 32)),
        ("full cores, over half of it this run's", "cpu", "6.3 with this run", made_up(full, 4, "-j", FakeMachine(busy=11.0), 8.5)),
        ("full slots, free cores", "slots", "try -j 7", made_up(full, 4, "-j", FakeMachine(busy=6.2), 6)),
        ("the same, cores used by others", None, "", made_up(full, 4, "-j", FakeMachine(busy=9.6), 6)),
        ("the same, memory for no more", None, "", made_up(full, 4, "-j", FakeMachine(busy=6.2, memory=3), 6)),
        ("the same, the machine's counters unreadable", None, "", made_up(full, 4, "-j", FakeMachine(busy=None), 6)),
        ("the same, a tenth of the processes' CPU unknown", None, "", made_up(full, 4, "-j", FakeMachine(busy=6.2), 6, lost=4)),
        ("one process, free cores", "slots", "try --shards 4", made_up([(0.0, 94.0, 2.0)], 1, None, FakeMachine(busy=2.0), 48, listing=0)),
        ("one process on two cores", None, "", made_up([(0.0, 94.0, 2.0)], 1, None, FakeMachine(cores=2, busy=0.6), 48, listing=0)),
        ("one of several machines' shards", "slots", "more of the shards", made_up([(0.0, 94.0, 2.0)], 1, "--shard", FakeMachine(busy=2.0), 48, listing=0)),
        ("a test nearly as long as the run", "longest-test", "p.C0#long took 30.0 s",
         made_up([(3.0, 34.5, 30.0), (3.0, 20.0, 2.0)], 2, "-j", FakeMachine(), 9)),
        ("shards ending far apart", "longest-shard", "--timings", made_up(shards, 4, "--shards", FakeMachine(busy=9.5), 20, listing=0)),
        ("the same, by --timings", "longest-shard", "already finished", made_up(shards, 4, "--shards", FakeMachine(busy=9.5), 20, listing=0, timings=True)),
        ("the same, with cores free too", "longest-shard", "", made_up([(0.0, 15.0, 1.0)] * 3 + [(0.0, 31.0, 1.0)], 4, "--shards", FakeMachine(busy=3.5), 10, listing=0)),
        ("processes killed for memory", "memory", "ended 2 of", made_up(full, 4, "-j", FakeMachine(memory=2, stress={"killed": 2}), 6)),
        ("a process killed on a host these nearly fill", "memory", "ended 1 of", made_up(full, 4, "-j", FakeMachine(memory=3, stress={"host_killed": 1}), 6)),
        ("a process killed on a host with room", "slots", "", made_up(full, 4, "-j", FakeMachine(busy=6.2, memory=64, stress={"host_killed": 1}), 6)),
        ("a machine that swapped", "memory", "swapped 9.0 GB", made_up(full, 4, "-j", FakeMachine(memory=4, stress={"swapped": 9 * G}), 6, 900)),
        ("a machine that swapped for others", "slots", "", made_up(full, 4, "-j", FakeMachine(busy=6.2, stress={"swapped": 9 * G}), 6)),
        ("ten seconds' work", None, "", made_up([(0.0, 9.0, 7.9)], 1, None, FakeMachine(busy=1.0), 5, listing=0)),
        ("shared suite budget", "slots", "try APKSIM_JOBS=7", made_up(stay, 4, "APKSIM_JOBS", FakeMachine(busy=6.2), 48, units=40)),
        ("shared budget too few units", None, "", made_up(stay, 4, "APKSIM_JOBS", FakeMachine(busy=6.2), 48, units=12)),
        ("workers, free cores", "slots", "try --workers 7", made_up(stay, 4, "--workers", FakeMachine(busy=6.2), 48, units=40)),
        ("the same, too few units for more", None, "", made_up(stay, 4, "--workers", FakeMachine(busy=6.2), 48, units=12)),
        ("one worker, free cores", "slots", "try --workers 4", made_up([(0.0, 94.0, 2.0)], 1, "--workers", FakeMachine(busy=2.0), 48, listing=0, units=40)),
        ("a replay, free cores", None, "", made_up([(0.0, 94.0, 2.0)], 1, "--replay-worker", FakeMachine(busy=2.0), 48, listing=0, units=40)),
        ("workers, full cores", "cpu", "more cores will", made_up(stay, 4, "--workers", FakeMachine(busy=11.0), 100, units=40)),
        ("the same, recycled", "cpu", "(recycled or isolated less)", made_up(full, 4, "--workers", FakeMachine(busy=11.0), 14, units=40)),
        ("workers, a long class begun last", "tail", "--timings with this", made_up(uneven, 4, "--workers", FakeMachine(busy=9.5), 20, units=40)),
        ("the same, its times remembered", "tail", "the next run starts the longest", made_up(uneven, 4, "--workers", FakeMachine(busy=9.5), 20, units=40, kept=True)),
        ("the same, by --timings", "tail", "fewer left than slots", made_up(uneven, 4, "--workers", FakeMachine(busy=9.5), 20, units=40, timings=True)),
        ("the same, the last a retry", "tail", "1 started then", made_up(stay + [(43.5, 80.0, 10.0)], 4, "--workers", FakeMachine(busy=9.5), 20, units=40)),
        ("the same, a test that leaves little to gain", "tail", "fewer left than slots",
         made_up([(0.0, 9.0, 1.0)] * 3 + [(0.0, 14.0, 10.1)], 4, "--workers", FakeMachine(busy=9.5), 15, units=40, listing=0)),
        # APKSIM_JOBS: four of eight slots without one throughout; then little of it; then cores that are full all the same.
        ("slots held back", "budget", "APKSIM_JOBS=4: slots that had work had no process for 160 of 344 slot-seconds, while about 6 of",
         made_up(full, 8, "-j", FakeMachine(busy=6.2), 6, waits=[(3.0, 43.0)] * 4, budget=(4, False))),
        ("the same, by auto, cores not free", "budget", "(auto): slots that had work had no process for 160 of 344 slot-seconds",
         made_up(full, 8, "-j", FakeMachine(busy=9.6), 6, waits=[(3.0, 43.0)] * 4, budget=(4, True))),
        ("the same, full cores", "cpu", "", made_up(full, 8, "-j", FakeMachine(busy=11.0), 14, waits=[(3.0, 43.0)] * 4, budget=(4, True))),
        ("a budget that held nothing back", "slots", "try -j 7, with APKSIM_JOBS=7 or more",
         made_up(full, 4, "-j", FakeMachine(busy=6.2), 6, budget=(4, False), auto=True)),
        ("a budget with room", "slots", "try --workers 7 (auto gave 4, for tests that compute more)",
         made_up(stay, 4, "--workers", FakeMachine(busy=6.2), 48, units=40, budget=(10, True), auto=True)),
        ("containers held back", "budget", "", made_up(full, 8, "-j", FakeMachine(), 6, containers=True, waits=[(3.0, 43.0)] * 4, budget=(4, False))),
        ("containers", None, "", made_up(full, 4, "-j", FakeMachine(busy=6.2), 6, containers=True)),
        ("containers, one long test", "longest-test", "", made_up([(3.0, 34.5, 30.0), (3.0, 20.0, 2.0)], 2, "-j", FakeMachine(), 9, containers=True)),
    ]:
        got = report["limit"] or (None, "")
        if got[0] != want or word not in got[1]:
            problems.append(f"{name}: {got}, expected {want} with '{word}'")
        if report["flag"] == "--workers" and ("shard" in got[1] or "--timings" in got[1] and "--timings" not in word):
            problems.append(f"{name}: advice that does not help workers: {got[1]}")
        if not all(isinstance(v, str) for _, v in accounting.properties(report)) or not accounting.lines(report):
            problems.append(f"{name}: no text")
    r = made_up(full, 4, "-j", FakeMachine(), 6)
    for key, want in (("wall", 43), ("busy", 163), ("idle", 9), ("cpu", 192), ("first_test", 3.5), ("tail", 0), ("tests", 160),
                      ("processes", 32), ("together", 2000 * 2 ** 20), ("most", 4)):
        if abs(r[key] - want) > 0.01:
            problems.append(f"{key} {r[key]}, expected {want}")
    # Neither busy nor idle, and no tail: 100 s in line before the listing (no floor either), then a slot that gets nothing.
    late = [(s + 100, e + 100, x) for s, e, x in full]
    r = made_up(late, 5, "-j", FakeMachine(), 6, listing=0, waits=[(0.0, 103.0)] * 5 + [(103.0, 143.0)], budget=(4, False))
    for key, want in (("wall", 143), ("busy", 160), ("idle", 0), ("waiting", 555), ("tail", 0), ("most", 4), ("floor", 2.0)):
        if abs(r[key] - want) > 0.01:
            problems.append(f"waiting for APKSIM_JOBS: {key} {r[key]}, expected {want}")
    r = made_up(shards, 4, "--shards", FakeMachine(), 20, listing=0, waits=[(12.0, 13.5)], budget=(4, False))
    if abs(r["tail"] - 23) > 0.01 or abs(r["tail_busy"] - 24.5) > 0.01:
        problems.append(f"a wait at the end: tail {r['tail']}, {r['tail_busy']} of it busy, expected 23 and 24.5")
    r = made_up(shards, 4, "--shards", FakeMachine(), 20, listing=0)
    if abs(r["tail"] - 24) > 0.01 or abs(r["idle"] - 69) > 0.01:
        problems.append(f"shards: tail {r['tail']}, idle {r['idle']}, expected 24 and 69")
    # A container with 2.5 CPUs of a 64-CPU host, and 4 GB; then a host with no limit, between two readings.
    real, platform, group = accounting._read, sys.platform, "/sys/fs/cgroup"
    files = {"/proc/self/cgroup": "0::/\n", group + "/cgroup.controllers": "cpu memory\n", group + "/cpu.max": "250000 100000\n",
             group + "/memory.max": "%d\n" % (4 * G), group + "/cpu.stat": "usage_usec 7000000\nuser_usec 1\n",
             group + "/memory.events": "low 0\noom 1\noom_kill 3\n", group + "/memory.pressure": "some avg10=0.00 total=2500000\n"}
    affinity = getattr(os, "sched_getaffinity", None)
    try:
        sys.platform, accounting._read = "linux", lambda path: files.get(path, "")
        os.sched_getaffinity = lambda pid: set(range(64))
        m = accounting.Machine()
        if (m.cores, m.memory, m.cpu()[1:], m.stress()) != (2.5, 4 * G, (7.0, None), {"killed": 3, "stalled": 2.5}):
            problems.append(f"a container's limits: {m.cores}, {m.memory}, {m.cpu()}, {m.stress()}")
        # 64 CPUs, the first two busy 3/8 of the time and the others wholly: all of them, then four of them by an
        # affinity mask (docker --cpuset-cpus), then those four with a cgroup v1 quota of three, whose use is not known.
        hz = os.sysconf("SC_CLK_TCK")
        before = "cpu 9 9 9 9 9 9 9 9 0 0\n" + "".join(f"cpu{n} 0 0 0 0 0 0 0 0 0 0\n" for n in range(64)) + "intr 5 5\n"
        after = "cpu 9 9 9 9 9 9 9 9 0 0\n" + "".join(
            f"cpu{n} {2 * hz} 0 {hz} {4 * hz} {hz} 0 0 0 5 5\n" if n < 2 else f"cpu{n} {8 * hz} 0 0 0 0 0 0 0 0 0\n"
            for n in range(64)) + "intr 5 5\n"
        quota = {"/sys/fs/cgroup/cpu/cpu.cfs_quota_us": "300000\n", "/sys/fs/cgroup/cpu/cpu.cfs_period_us": "100000\n"}
        for name, cpus, more, cores, want in (("a host", 64, {}, 64, 62.75), ("four CPUs of a host", 4, {}, 4, 2.75),
                                              ("a cgroup v1 quota", 4, quota, 3, None)):
            os.sched_getaffinity = lambda pid: set(range(cpus))
            files = dict(more, **{"/proc/stat": before, "/proc/vmstat": "pswpin 1\npswpout 2\noom_kill 0\n"})
            m = accounting.Machine()
            a = m.cpu()
            files["/proc/stat"] = after
            busy = m.busy_cores((a[0] - 8,) + a[1:], m.cpu())
            if m.cores != cores or (busy is None) != (want is None) or want and abs(busy - want) > 0.01:
                problems.append(f"{name}: {m.cores} cores, {busy} busy, expected {cores} and {want}")
            if m.stress() != {"swapped": 3 * os.sysconf("SC_PAGE_SIZE"), "host_killed": 0}:
                problems.append(f"{name}: {m.stress()}")
    finally:
        sys.platform, accounting._read = platform, real
        if affinity:
            os.sched_getaffinity = affinity
        else:
            del os.sched_getaffinity
    # An error in a hook reaches nobody but the report: here a machine that cannot be read, and a process that cannot
    # be noted.
    account = accounting.Account()
    account.begin(0.0)
    account.machine = None
    account.ran(0.0, 1.0, None, False)
    first = account.error or ""
    if account.spawned(object()) or account.reaped(object(), None) or "in ran" not in first or account.error != first:
        problems.append(f"errors in the hooks: {first!r}, then {account.error!r}")
    return problems


def main():
    ok = True
    only = sys.argv[1:]  # scenarios named on the command line run alone
    if not only or "limits" in only:
        problems = check_limits()
        ok = not problems
        print(("ok   limits" if ok else "FAIL limits: ") + "; ".join(problems))
    if only == ["limits"]:
        sys.exit(0 if ok else 1)
    items = [(sc, spec) for sc, spec in SCENARIOS.items() if not only or sc in only]
    workers = min(4, len(items), max(1, os.cpu_count() or 4))
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, workers)) as ex:
        for sc, problems, stdout, stderr in ex.map(run_scenario, items):
            print(f"{'ok  ' if not problems else 'FAIL'} {sc}: " + ("; ".join(problems) or stdout))
            if problems:
                ok = False
                sys.stderr.write(stderr)
        for (given, _), problems in zip(USAGE.items(), ex.map(check_usage, USAGE.items()) if not only or "usage" in only else ()):
            print(f"{'ok  ' if not problems else 'FAIL'} refused: {given}" + ("".join(": " + p for p in problems)))
            ok = ok and not problems
    if not only or "no-launcher" in only:
        problems = check_no_launcher()
        print(f"{'ok  ' if not problems else 'FAIL'} --workers with no process that can be started" + "".join(": " + p for p in problems))
        ok = ok and not problems
    if not only or "ahead-lines" in only:
        problems = check_ahead_lines()
        print(f"{'ok  ' if not problems else 'FAIL'} lines of a setup ahead" + "".join(": " + p for p in problems))
        ok = ok and not problems
    if not only or "remembered" in only:
        problems = check_remembered()
        print(f"{'ok  ' if not problems else 'FAIL'} remembered times" + "".join(": " + p for p in problems))
        ok = ok and not problems
    if not only or "shares" in only:
        problems = check_shares()
        print(f"{'ok  ' if not problems else 'FAIL'} shares of machines with different --workers" + "".join(": " + p for p in problems))
        ok = ok and not problems
    sys.exit(0 if ok else 1)


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return ""


def still_alive(pid):
    """Whether [pid] runs a second from now (a killed process's parent may take a moment to reap it)."""
    for _ in range(10):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        if subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip().startswith("Z"):
            return False
        time.sleep(0.1)
    return True


if sys.argv[1:2] in (["--fake"], ["--fake-docker"]):
    # A stand-in that a SIGQUIT ends (hang-docker-client-exits' client, or one that --test-timeout reaches before it
    # has a handler of its own, on a busy machine) exits instead of taking the signal's default action: for that one
    # macOS writes a crash report, and for a framework Python shows a "Python quit unexpectedly" window. (On every
    # system: a SIGQUIT that whatever started the check ignores, as a shell's `&` does, ends the stand-in too.)
    signal.signal(signal.SIGQUIT, lambda sig, _: os._exit(128 + sig))
if len(sys.argv) > 1 and sys.argv[1] == "--fake":
    COUNTED[0] = os.environ["CHECK_SCENARIO"].startswith("jobs")
    if COUNTED[0]:
        busy("+")
    try:
        fake()
    finally:
        if COUNTED[0]:
            sys.stdout.flush()
            busy("-")
elif len(sys.argv) > 1 and sys.argv[1] == "--fake-docker":
    fake_docker()
else:
    main()
