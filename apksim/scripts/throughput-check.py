#!/usr/bin/env python3
"""Checks throughput.py without apksim, an APK or a JVM: the real throughput.py and instrument.py run with
`--apksim "throughput-check.py --fake"`, and this script then plays apksim --instrument with a small made-up suite whose
tests burn a known amount of CPU, one of which only sleeps, one of which skips in a process of its own, and which hold a known
amount of memory. Usage: throughput-check.py
Checked: the arms and their order, what a run's numbers are made of (CPU of the grandchildren, peak memory of all
processes at once, wall time without the wrapper's wait), the results that differ by arm, the JSON, pooling two files,
bad arguments, a run with no results or only part of the suite, tests that pass only when run again alone, a
signal (nothing is left running), containers (a stand-in `docker`), and the cgroup limits' files.
On Windows check the XML comparisons and job accounting with a stand-in runner and its short-lived child."""
import glob, json, math, os, shlex, signal, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = [(f"p.C{c}", f"m{m}") for c in range(3) for m in range(3)] + [("p.Slow", "sleeps"), ("p.Alone", "skipsAlone")]
BURN, SLEEP, HOLD_MB = 0.1, 1.5, 150
LIFE = 1.3  # a stand-in lives at least this long, so that throughput.py's sampling (twice a second) sees it


def java_hash(s):
    h = 0
    for ch in s:
        h = (31 * h + ord(ch)) & 0xFFFFFFFF
    return h - (1 << 32) if h >= 1 << 31 else h


def fake():
    assert os.environ.get("APKSIM_TIMINGS") == "off"
    args, e, born = sys.argv[2:], {}, time.monotonic()
    for i, w in enumerate(args):
        if w == "-e":
            e[args[i + 1]] = args[i + 2]
    if "--pooled" in args:
        data, born = sys.stdin.buffer.read().decode(), time.monotonic()
        if not data:
            return
        parts = data.split("\0")
        e.update(zip(parts[0:-1:2], parts[1::2]))
    if "--broken" in args:
        sys.exit("a broken apksim")
    if "--prepare" in args and e.get("log") != "true":  # only fills the APKs' caches: runs no test
        return
    if "--pids" in args and e.get("log") != "true":
        with open(args[args.index("--pids") + 1], "a") as f:
            f.write(f"{os.getpid()}\n")
        time.sleep(60)
    tests = [t for t in TESTS if not e.get("class") or "#".join(t) in e["class"].split(",")]
    if "numShards" in e:
        tests = [(c, m) for c, m in tests
                 if abs(int(math.fmod(java_hash(f"{m}({c})"), int(e["numShards"])))) == int(e["shardIndex"])]
    held = bytearray(os.urandom(1 << 20) * HOLD_MB) if e.get("log") != "true" else b""
    for n, (c, m) in enumerate(tests):
        block = f"INSTRUMENTATION_STATUS: class={c}\nINSTRUMENTATION_STATUS: numtests={len(tests)}\nINSTRUMENTATION_STATUS: test={m}\n"
        print(block + "INSTRUMENTATION_STATUS_CODE: 1", flush=True)
        if e.get("log") != "true":
            end = time.process_time() + BURN
            while m != "sleeps" and time.process_time() < end:
                pass
            if m == "sleeps":
                time.sleep(SLEEP)
        skips = m == "skipsAlone" and len(tests) == 1 and e.get("log") != "true"
        if "--shy" in args and (c, m) == TESTS[0] and len(tests) > 1 and e.get("log") != "true":
            print(block + "INSTRUMENTATION_STATUS: stack=java.lang.AssertionError: not alone\nINSTRUMENTATION_STATUS_CODE: -2", flush=True)
            continue
        print(block + f"INSTRUMENTATION_STATUS_CODE: {-4 if skips else 0}", flush=True)
    if held:
        time.sleep(max(0.0, born + LIFE - time.monotonic()))
    print("INSTRUMENTATION_CODE: -1")


def fake_docker():
    """`docker run [--cidfile F] [--entrypoint cat] IMAGE ...`: /proc/stat of a 3-CPU engine 10 s busier at each read,
    else the stand-in apksim."""
    args = sys.argv[3:]
    if "cat" in args:
        with open(os.environ["CHECK_STAT"], "a+") as f:
            f.write("x")
            f.seek(0)
            n = 1000 * len(f.read())
        print(f"cpu {n} 0 0 999 999 0 0 999 0 0\ncpu0 1\ncpu1 1\ncpu2 1\nintr 5")
        return
    rest = args[args.index("image") + 1:]
    os.execv(sys.executable, [sys.executable, os.path.abspath(__file__), "--fake", *rest])


def run(*args, status=0, env=None):
    r = subprocess.run([sys.executable, os.path.join(HERE, "throughput.py"), *args], capture_output=True, text=True,
                       env=dict(os.environ, **(env or {})))
    assert r.returncode == status, f"{args}: exit {r.returncode}, not {status}\n{r.stdout}\n{r.stderr}"
    return r.stdout + r.stderr


def comparable(tmp):
    """The same number of tests can hide a missing case, a duplicate or a different skip."""
    import throughput as t

    def outcome(*cases):
        path = os.path.join(tmp, "results.xml")
        with open(path, "w") as f:
            f.write("<testsuite>" + "".join(f'<testcase classname="C" name="{c}">{status}</testcase>'
                                           for c, status in cases) + "</testsuite>")
        return t.read_xml(path)

    a, b, skip = ("a", ""), ("b", ""), ("b", "<skipped/>")
    assert outcome(a, b)[-1] == outcome(b, a)[-1]
    assert outcome(a, b)[-1] != outcome(a, a)[-1]
    assert outcome(a, b)[-1] != outcome(a, skip)[-1]
    assert outcome(("a", "<error/>"))[1] == {"C#a": "failed"}


def reports(tmp):
    def report(name, *tests, suite="app"):
        path = os.path.join(tmp, name + ".xml")
        with open(path, "w") as f:
            f.write(f'<testsuites tests="{len(tests)}"><testsuite name="{suite}" tests="{len(tests)}">'
                    + "".join(f'<testcase classname="C" name="{m}">{result}</testcase>' for m, result in tests)
                    + "</testsuite></testsuites>")
        return path

    a, b = ("a", ""), ("b", "<skipped/>")
    base = report("base", a, b)
    same = report("same", b, a)
    assert "matched all 2" in run("--compare-xml", base, same)
    out = run("--compare-xml", base, same, report("duplicate", a, a), status=1)
    assert "missing 1 x app C#b (skipped)" in out and "extra 1 x app C#a (passed)" in out
    retry = '<properties><property name="apksim.retried" value="1"/></properties>'
    for bad in (report("empty"), report("skip", a, ("b", "")), report("suite", a, b, suite="other"),
                report("failure", ("a", "<failure/>"), b), report("retry", ("a", retry), b)):
        run("--compare-xml", base, bad, status=1)
        run("--compare-xml", bad, base, status=1)
    run("--compare-xml", base, status=2)


def windows(tmp):
    import ctypes
    import throughput as t
    from unittest.mock import patch

    # All the work is in a grandchild that exits before the runner. A failed test must survive either path.
    child = """import time
held = bytearray(48 << 20)
end = time.process_time() + 0.125
while time.process_time() < end:
    pass"""
    runner = """import os, subprocess, sys
assert os.environ['APKSIM_TIMINGS'] == 'off' and not sys.stdin.read()
subprocess.run([sys.executable, '-c', sys.argv[1]], check=True)
with open(sys.argv[2], 'x') as f:
    f.write('<testsuite><testcase classname="C" name="m"><failure/></testcase></testsuite>')
sys.exit(7)"""

    def measure():
        xml = os.path.join(tmp, "test results.xml")
        spec = dict(cmd=[sys.executable, "-c", runner, child, xml], log=os.path.join(tmp, "run.log"), xml=xml)
        r = t.measure(spec)
        assert r["status"] == 7 and r["tests"] == 1 and r["not_passed"] == {"C#m": "failed"}, r
        assert r["rss_mb"] is None and r["processes"] is None and r["others_cores"] is None, r
        os.remove(xml)
        return r

    r = measure()
    assert r["cpu_s"] >= 0.12 and r["private_mb"] > r["largest_mb"] >= 48, r
    # A host can forbid nesting. Do not query its job or re-run the test on assignment failure.
    kernel = ctypes.WinDLL("kernel32")
    kernel.AssignProcessToJobObject = lambda *args: False
    with patch.object(ctypes, "WinDLL", return_value=kernel):
        fallback = measure()
    assert fallback["outcomes_sha256"] == r["outcomes_sha256"]
    assert all(fallback[k] is None for k in ("cpu_s", "private_mb", "largest_mb")), fallback


def workers(tmp):
    """Exercise the worker protocol with instrument-check's stand-in, including automatic sizing."""
    path = os.path.join(tmp, "workers.json")
    launcher = shlex.join([sys.executable, os.path.join(HERE, "instrument-check.py"), "--fake"])
    run("app.apk", "test.apk", "--apksim", launcher, "--arms", "workers-2 workers-auto", "--rounds", "1",
        "--json", path, env={"CHECK_SCENARIO": "workers", "CHECK_DIR": tmp})
    with open(path) as f:
        doc = json.load(f)
    assert doc["arms"] == {"workers-2": "--workers 2", "workers-auto": "--workers auto"}
    assert [(r["tests"], r["status"]) for r in doc["runs"]] == [(9, 0), (9, 0)], doc["runs"]


def grid(tmp):
    path, wraps = os.path.join(tmp, "a.json"), os.path.join(tmp, "wraps")
    apksim = shlex.join([sys.executable, os.path.abspath(__file__), "--fake"])
    wrap = shlex.join(["sh", "-c", f'[ -e {shlex.quote(wraps)} ] || sleep 5; date +%s >> {shlex.quote(wraps)}; "$@"; date +%s >> {shlex.quote(wraps)}', "sh"])
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arms", "one shards-3 groups-2", "--arm", "alone=--isolate -j 3",
              "--rounds", "2", "--wrap", wrap, "--json", path, "--markdown", os.path.join(tmp, "a.md"),
              "--logs", os.path.join(tmp, "logs"), "--", "-e", "extra", "1", "--", "--device", "tablet")
    with open(path) as f:
        doc = json.load(f)
    names = ["one", "shards-3", "groups-2", "alone"]
    assert [r["arm"] for r in doc["runs"]] == names + names[::-1], doc["runs"]
    spans = [int(x) for x in open(wraps).read().split()]
    assert len(spans) == 18, "the warm-up and 8 runs, each under --wrap"
    for r in doc["runs"]:
        assert r["tests"] == len(TESTS) and r["status"] == 0, r
        # The stand-ins' own work, two processes below the measuring one; their start-ups come on top.
        assert BURN * (len(TESTS) - 1) <= r["cpu_s"] <= 20, r
        assert r["wall_s"] >= SLEEP, r
        assert r["rss_mb"] > 0, r  # (how much stays resident is the kernel's choice: a Mac compresses idle pages)
        assert r["longest"][0][0] == "p.Slow#sleeps" and r["longest"][0][1] >= SLEEP - 0.01, r["longest"]
        assert r["private_mb"] >= HOLD_MB, r
    by = doc["summary"]
    assert doc["warm_up"]["wall_s"] <= spans[1] - spans[0] + 1, f"the wrapper's 5 s are not the run's: {doc['warm_up']}, {spans}"
    assert by["one"]["processes"] <= 1 < by["shards-3"]["processes"], by
    assert by["alone"]["skipped"] == [1, 1] and by["one"]["skipped"] == [0, 0], by
    assert "left_out" not in by["one"] and "left_out" not in by["shards-3"]
    assert all("outcomes differ" in by[key]["left_out"] for key in ("groups-2", "alone"))
    # groups-2: p.Alone's one test is a group of one, so a process of its own too
    for line in ("p.Alone#skipsAlone passed -> skipped: groups-2, alone",
                 "longest single test: 1.", "(p.Slow#sleeps)", "fastest: "):
        assert line in out, f"no {line!r} in\n{out}"
    assert "| `shards-3` |" in open(os.path.join(tmp, "a.md")).read()
    log = open(os.path.join(tmp, "logs", "round1-alone.log")).read()
    assert "11 tests in" in log, log
    # One file again, and two pooled: twice the runs. Another suite's file is refused.
    assert "shards-3" in run("--table", path)
    both = run("--table", path, path, "--markdown", os.path.join(tmp, "b.md"))
    assert "skipped: groups-2, alone\n" in both and "medians of 4 runs" in open(os.path.join(tmp, "b.md")).read(), both
    # Unstable baseline, older records and nonzero exits cannot supply a recommendation.
    import throughput as t
    first = doc["runs"][0]
    for changes in ({"outcomes_sha256": "different"}, {"status": 1}, {"outcomes_sha256": None}):
        changed = dict(doc, runs=[dict(first, **changes)] + doc["runs"][1:])
        assert all("left_out" in a for a in t.summarise(changed).values())
    doc["runs"][0]["others_cores"], doc["runs"][1]["others_cores"] = 1e6, 0
    busy = os.path.join(tmp, "busy.json")
    with open(busy, "w") as f:
        json.dump(doc, f)
    assert "left out 1 of 8 runs" in run("--table", busy, "--max-others", "1000")
    doc["test"] = "other.apk"
    other = os.path.join(tmp, "other.json")
    with open(other, "w") as f:
        json.dump(doc, f)
    run("--table", path, other, status=1)


def errors(tmp):
    apksim = shlex.join([sys.executable, os.path.abspath(__file__), "--fake"])
    for bad in (["--arms", "two"], ["--arms", "workers-"], ["--arms", "workers-0"], ["--arms", "shards-0"], ["--arm", "x"], ["--arms", "one", "--arm", "one=-j 2"]):
        assert "arm" in run("app.apk", "test.apk", *bad, status=1)
    run("app.apk", "test.apk", "--rounds", "0", status=2)
    run("app.apk", status=2)
    # A process that dies at its start is quick, and so is an arm that ran part of the suite: neither is the fastest. No
    # test at all is no result: exit 1.
    path = os.path.join(tmp, "broken.json")
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arms", "one shards-2", "--arm", "dead=-- --broken",
              "--arm", "part=-e class p.C0#m0", "--rounds", "1", "--no-warm-up", "--json", path, status=1)
    doc = json.load(open(path))
    assert "no test ran" in doc["runs"][2]["error"] and doc["summary"]["dead"]["runs"] == 0, doc
    assert "dead is not compared with the others: no results" in out, out
    assert f"part is not compared with the others: ran 1 of {len(TESTS)} tests" in out, out
    assert "fastest: one" in out or "fastest: shards-2" in out, out
    # instrument.py itself failing (an option it lacks) leaves no XML: no result, and exit 1.
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arm", "bad=--no-such-option", "--rounds", "1", "--no-warm-up", status=1)
    assert "no results" in out and "no-such-option" in out, out


def retries(tmp):
    """p.C0#m0 fails beside other tests and passes alone, where the groups' --retry-isolated runs it again."""
    path, apksim = os.path.join(tmp, "r.json"), shlex.join([sys.executable, os.path.abspath(__file__), "--fake"])
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arms", "isolate-3 one groups-2", "--rounds", "1", "--no-warm-up",
              "--json", path, "--", "--", "--shy")
    doc = json.load(open(path))
    by = {r["arm"]: r for r in doc["runs"]}
    assert by["groups-2"]["retried"] == {"p.C0#m0": "java.lang.AssertionError: not alone"}, by["groups-2"]
    assert [(s["failed"], s["retried"]) for s in doc["summary"].values()] == [([0], [0]), ([1], [0]), ([0], [1])], doc["summary"]
    assert "p.C0#m0 passed -> failed beside others, passed alone: groups-2" in out and "1 retried alone" in out, out
    assert "p.C0#m0 passed -> failed: one" in out, out
    assert "failed tests" in doc["summary"]["one"]["left_out"]
    assert "retried tests" in doc["summary"]["groups-2"]["left_out"]
    assert "fastest:" not in out
    del by["groups-2"]["retried"]  # a file from before the count
    with open(path, "w") as f:
        json.dump(doc, f)
    run("--table", path)


def signals(tmp):
    """SIGTERM to throughput.py alone, during a run under a wrapper that stays its parent, and while the wrapper waits."""
    pids, temp = os.path.join(tmp, "pids"), os.path.join(tmp, "tmp")
    os.makedirs(temp)
    apksim = shlex.join([sys.executable, os.path.abspath(__file__), "--fake"])
    started = os.path.join(tmp, "started")
    for wrap, sign in (('"$@"; exit $?', pids), (f"echo $$ > {shlex.quote(started)}; sleep 60; \"$@\"", started)):
        p = subprocess.Popen([sys.executable, os.path.join(HERE, "throughput.py"), "app.apk", "test.apk", "--apksim", apksim,
                              "--arms", "shards-2", "--no-warm-up", "--wrap", shlex.join(["sh", "-c", wrap, "sh"]),
                              "--", "--", "--pids", pids], env=dict(os.environ, TMPDIR=temp), stdout=subprocess.DEVNULL)
        want, end = 2 if sign == pids else 1, time.monotonic() + 30
        while not os.path.exists(sign) or len(open(sign).read().split()) < want:
            assert time.monotonic() < end and p.poll() is None, f"never started: {wrap}"
            time.sleep(0.1)
        p.terminate()
        assert p.wait(20) == 128 + signal.SIGTERM, p.returncode
        time.sleep(0.5)
        for pid in map(int, open(sign).read().split()):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                continue
            if subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()[:1] in ("Z", ""):
                continue  # ended, and not yet reaped by the process that took it over
            raise AssertionError(f"process {pid} outlived throughput.py ({wrap})")
        assert not glob.glob(os.path.join(temp, "throughput-*")), os.listdir(temp)


def containers(tmp):
    docker = os.path.join(tmp, "docker")
    with open(docker, "w") as f:
        f.write(f"#!/bin/sh\nexec {shlex.quote(sys.executable)} {shlex.quote(os.path.abspath(__file__))} --fake-docker \"$@\"\n")
    os.chmod(docker, 0o755)
    path = os.path.join(tmp, "c.json")
    run("app.apk", "test.apk", "--apksim", f"{docker} run --rm image", "--arms", "shards-2", "--rounds", "1", "--json", path,
        env={"CHECK_STAT": os.path.join(tmp, "stat")})
    r = json.load(open(path))["runs"][0]
    assert r["tests"] == len(TESTS), r
    if sys.platform == "linux":  # (there the host's own /proc/stat and processes)
        assert r["cpu_s"] > 0 and r["rss_mb"] > 0, r
    else:
        assert r["cpu_s"] == 10 and r["cores"] == 3 and r["rss_mb"] is None, r


def limits(tmp):
    sys.path.insert(0, HERE)
    import throughput as t
    root, proc = os.path.join(tmp, "cgroup"), os.path.join(tmp, "self-cgroup")
    os.makedirs(os.path.join(root, "a", "b"))

    def put(path, text):
        with open(os.path.join(root, path), "w") as f:
            f.write(text)
    with open(proc, "w") as f:
        f.write("0::/a/b\n")
    assert t.cgroup_cores(root, proc) is None and t.cgroup_memory(root, proc) is None
    put("a/b/cpu.max", "max 100000\n")
    put("a/cpu.max", "250000 100000\n")  # a parent's limit applies too
    put("a/b/memory.max", "max\n")
    put("a/memory.max", "4294967296\n")
    assert t.cgroup_cores(root, proc) == 2.5 and t.cgroup_memory(root, proc) == 4 << 30
    put("cpu.max", "150000 100000\n")  # in a container: its own limit at the root of what it sees
    assert t.cgroup_cores(root, os.path.join(tmp, "none")) == 1.5
    assert t.stat_busy("cpu  100 20 30 900 50 6 4 70 0 0\ncpu0 1 2\ncpu1 1 2\nintr 9\n") == (1.6, 2)
    for cores in (1, 2, 2.5, 3, 4, 8, 12, 16, 64):
        for family in t.FAMILIES:
            sizes = t.sizes(family, cores)
            assert sizes == sorted(set(sizes)) and sizes[0] >= 1 and len(sizes) <= 6, (family, cores, sizes)
    assert t.sizes("shards", 4) == [2, 3, 4, 6] and t.sizes("shards", 12) == [2, 3, 4, 6, 8, 12]
    arms = dict(t.parse_arms("workers workers-5 workers-auto groups-auto", [], 4))
    assert list(arms) == ["workers-2", "workers-3", "workers-4", "workers-6", "workers-5", "workers-auto", "groups-auto"]
    assert arms["workers-5"] == ["--workers", "5"] and arms["workers-auto"] == ["--workers", "auto"]
    assert arms["groups-auto"] == ["--isolate", "-j", "auto", "--group-size", "10", "--retry-isolated", "1"]
    m = t.machine()
    assert m["cores"] > 0 and m["memory_mb"] > 0 and t.machine_text(m)
    cmd, apksim = t.command("a", "t", ["--shards", "2", "--", "--jvm", "-Dx"], ["-e", "k", "v", "--", "--device", "tablet"], None, "x")
    assert cmd[2:] == ["a", "t", "--xml", "x", "--shards", "2", "-e", "k", "v", "--", "--jvm", "-Dx", "--device", "tablet"], cmd
    cmd, apksim = t.command("a", "t", ["/o/instrument.py", "--apksim", "docker run i"], [], "other", "x")
    assert cmd[1] == "/o/instrument.py" and "other" not in cmd and apksim == "docker run i", cmd


if __name__ == "__main__":
    if sys.argv[1:2] == ["--fake"]:
        fake()
    elif sys.argv[1:2] == ["--fake-docker"]:
        fake_docker()
    else:
        checks = (limits, comparable, reports, workers, errors, retries, signals, containers, grid)
        for check in (comparable, reports, windows) if os.name == "nt" else checks:
            with tempfile.TemporaryDirectory(prefix="throughput-check-") as tmp:
                t0 = time.time()
                check(tmp)
                print(f"ok   {check.__name__} ({time.time() - t0:.1f} s)", flush=True)
