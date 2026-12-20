#!/usr/bin/env python3
"""Checks throughput.py without apksim, an APK or a JVM: the real throughput.py and instrument.py run with
`--apksim "throughput-check.py --fake"`, and this script then plays apksim --instrument with a small made-up suite whose
tests burn a known amount of CPU, one of which only sleeps, one of which skips in a process of its own, and which hold a known
amount of memory. Usage: throughput-check.py
Checked: the arms and their order, what a run's numbers are made of (CPU of the grandchildren, peak memory of all
processes at once, wall time without the wrapper's wait), the results that differ by arm, the JSON, pooling two files,
bad arguments, a run with no results, containers (a stand-in `docker`), and the cgroup limits' files."""
import json, math, os, shlex, subprocess, sys, tempfile, time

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


def grid(tmp):
    path, wraps = os.path.join(tmp, "a.json"), os.path.join(tmp, "wraps")
    apksim = shlex.join([sys.executable, os.path.abspath(__file__), "--fake"])
    wrap = shlex.join(["sh", "-c", f'[ -e {shlex.quote(wraps)} ] || sleep 8; echo w >> {shlex.quote(wraps)}; exec "$@"', "sh"])
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arms", "one shards-3 groups-2", "--arm", "alone=--isolate -j 3",
              "--rounds", "2", "--wrap", wrap, "--json", path, "--markdown", os.path.join(tmp, "a.md"),
              "--logs", os.path.join(tmp, "logs"), "--", "-e", "extra", "1", "--", "--device", "tablet")
    with open(path) as f:
        doc = json.load(f)
    names = ["one", "shards-3", "groups-2", "alone"]
    assert [r["arm"] for r in doc["runs"]] == names + names[::-1], doc["runs"]
    assert len(open(wraps).read().split()) == 9, "the warm-up and 8 runs, each under --wrap"
    for r in doc["runs"]:
        assert r["tests"] == len(TESTS) and r["status"] == 0, r
        # The stand-ins' own work, two processes below the measuring one; their start-ups come on top.
        assert BURN * (len(TESTS) - 1) <= r["cpu_s"] <= 20, r
        assert r["wall_s"] >= SLEEP, r
        assert r["rss_mb"] > 0, r  # (how much stays resident is the kernel's choice: a Mac compresses idle pages)
        assert r["longest"][0][0] == "p.Slow#sleeps" and r["longest"][0][1] >= SLEEP - 0.01, r["longest"]
        assert r["private_mb"] >= HOLD_MB, r
    by = doc["summary"]
    assert doc["warm_up"]["wall_s"] < 8, f"the wrapper's 8 s are not the run's: {doc['warm_up']}"
    assert by["one"]["processes"] <= 1 < by["shards-3"]["processes"], by
    assert by["alone"]["skipped"] == [1, 1] and by["one"]["skipped"] == [0, 0], by
    # groups-2: p.Alone's one test is a group of one, so a process of its own too
    for line in ("alone: p.Alone#skipsAlone passed -> skipped (2 of 2 runs)", "groups-2: p.Alone#skipsAlone",
                 "longest single test: 1.", "(p.Slow#sleeps)", "fastest: "):
        assert line in out, f"no {line!r} in\n{out}"
    assert "| `shards-3` |" in open(os.path.join(tmp, "a.md")).read()
    log = open(os.path.join(tmp, "logs", "round1-alone.log")).read()
    assert "11 tests in" in log, log
    # One file again, and two pooled: twice the runs. Another suite's file is refused.
    assert "shards-3" in run("--table", path)
    both = run("--table", path, path, "--markdown", os.path.join(tmp, "b.md"))
    assert "(4 of 4 runs)" in both and "medians of 4 runs" in open(os.path.join(tmp, "b.md")).read(), both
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
    for bad in (["--arms", "two"], ["--arms", "shards-0"], ["--arm", "x"], ["--arms", "one", "--arm", "one=-j 2"]):
        assert "arm" in run("app.apk", "test.apk", *bad, status=1)
    run("app.apk", "test.apk", "--rounds", "0", status=2)
    run("app.apk", status=2)
    # A suite whose process gives nothing: instrument.py reports it as failed; that is a result, with no test in it.
    path = os.path.join(tmp, "broken.json")
    run("app.apk", "test.apk", "--apksim", apksim, "--arms", "one", "--rounds", "1", "--no-warm-up", "--json", path,
        "--", "--", "--broken")
    doc = json.load(open(path))
    assert doc["runs"][0]["tests"] == 0 and doc["summary"]["one"]["failed"] == [1], doc
    # instrument.py itself failing (an option it lacks) leaves no XML: no result, and exit 1.
    out = run("app.apk", "test.apk", "--apksim", apksim, "--arm", "bad=--no-such-option", "--rounds", "1", "--no-warm-up", status=1)
    assert "no results" in out and "no-such-option" in out, out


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
        for check in (limits, errors, containers, grid):
            with tempfile.TemporaryDirectory(prefix="throughput-check-") as tmp:
                t0 = time.time()
                check(tmp)
                print(f"ok   {check.__name__} ({time.time() - t0:.1f} s)", flush=True)
