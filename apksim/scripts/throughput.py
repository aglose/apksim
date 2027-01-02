#!/usr/bin/env python3
"""Measures how many instrumented tests a minute this machine runs, over a grid of instrument.py configurations.

Usage: throughput.py APP.apk TEST.apk [--rounds N] [--arms "NAME..."] [--arm NAME=OPTIONS]... [--apksim CMD] [--wrap CMD]
                     [--json FILE] [--markdown FILE] [--logs DIR] [--max-others CORES] [--no-warm-up] [-- INSTRUMENT_OPTION... [-- APKSIM_OPTION...]]
       throughput.py --table FILE.json... [--max-others CORES]   the table again, from one or more --json files (their runs pooled)
       throughput.py --compare-xml BASE.xml RUN.xml...  check ordinary instrument.py reports, including --suites
       throughput.py --machine                what the machine offers: cores and memory, limits of a container included

An arm is one way to run the whole suite, given as instrument.py options. The built-in names (--arms, default
`one shards groups isolate`): `one` (one process), `workers-N` (--workers N), `shards-N` (--shards N), `isolate-N` (--isolate -j N), `groups-N`
(--isolate -j N --group-size 10 --retry-isolated 1); a family without a number is several sizes chosen for this
machine's usable cores. Use -auto in place of -N for instrument.py's own choice.
--arm NAME=OPTIONS adds one of your own (`--arm 'timed-4=--shards 4 --timings last.xml'`;
repeatable; with no --arms, only those run); its first word may be another instrument.py, to compare two checkouts.
What follows `--` is given to every arm: `-- -e package a.b -- --timezone America/New_York`. --isolate pays a process
start for every test, so its arms can take ten times as long as the others: leave them out or narrow the suite.

The arms run interleaved, --rounds times (default 3), every second round in reverse, after one unmeasured run of one
process that fills the class cache (--no-warm-up skips it; it is reported apart: what a first run costs). --wrap CMD
runs every measured run under CMD (a lock shared with other work on the machine, `nice`, ...): the clock starts inside
it, so a wait for the lock does not count.

For each arm, medians over its runs: wall time (and its range), tests a minute (every test the run reported, skipped ones
too, so that arms compare), CPU-seconds in all and a test (user + system of instrument.py and every process under it,
from wait4), cores busy (CPU-seconds / wall, and in brackets its share of the usable cores), the peak memory of all its processes together, sampled
twice a second (`rss` adds up resident sizes, as fleet.py does, so pages the processes share count once each;
`private` is what they do not share: the physical footprint on a Mac, anonymous memory and swap on Linux; a Mac short
of memory compresses idle pages, which leave `rss` and stay in `private`, so size a machine by `private`), the most
processes over 100 MB at once, failures, retries and skips. `retried` are the tests that failed beside others and ran again in
a process of their own (--retry-isolated): passing there is no failure, so they are counted and named apart, and
their second run is in the arm's time and CPU. Below the table: the tests that ended differently from the first arm's, the
longest single test (no run can be shorter), and the cheapest arm within 10% of the fastest, among arms whose every
run passed without retries and matched the first arm's test names and skips. Put a known-good schedule first. `others` is the CPU the rest
of the machine used meanwhile, in cores: a run beside a busy neighbour is not comparable with one beside an idle machine, and --max-others CORES leaves such runs
out of the table (the JSON keeps every run).

Usable cores are the CPU affinity's and the cgroup's quota, not the host's. With --apksim "docker run ..." a test
process is not a child of this script: the CPU time is then the whole machine's (/proc/stat, read through a container
when the Docker engine is in a VM), so measure on an otherwise idle engine; the memory is that of the containers
started meanwhile on Linux, and not measured elsewhere. Better: run this script inside one container, as instrument.py
is run there (docs/parallel.md "Measuring a machine").
Windows: use -- --engine art -- --headless --no-network for local APKs. A Windows job counts CPU time and peak
private committed memory (the whole job and the largest process), including short-lived children. When the host
disallows a nested job only wall time and test results are available. RSS, process counts and system load are unavailable.
Exits 1 when a run gave no results or ran no test. A suite's own failures are reported, not an error. On Unix SIGINT, SIGTERM and
SIGHUP end the run under way with all its processes first."""
import argparse, ctypes, hashlib, json, os, platform, shlex, signal, statistics, subprocess, sys, tempfile, threading, time
import xml.etree.ElementTree as ET
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
MB = 1024 * 1024
GROUPS = "--isolate -j {n} --group-size 10 --retry-isolated 1"
FAMILIES = {"workers": "--workers {n}", "shards": "--shards {n}", "isolate": "--isolate -j {n}", "groups": GROUPS}
STOPS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP) if os.name != "nt" else ()
BIG_MB = 100  # a process counts as a test process above this private size (the scripts and launchers stay below it)


# --- the machine -----------------------------------------------------------------------------------------------------

def cgroup_dirs(root="/sys/fs/cgroup", proc="/proc/self/cgroup"):
    """This process's cgroup folders (v2), from its own up to the root: a limit on any of them applies."""
    path = "/"
    try:
        with open(proc) as f:
            path = next((line.strip().split("::", 1)[1] for line in f if line.startswith("0::")), "/")
    except OSError:
        pass
    out, path = [], path.strip("/")
    while path:
        out.append(os.path.join(root, path))
        path = os.path.dirname(path)
    return out + [root]


def read_words(path):
    try:
        with open(path) as f:
            return f.read().split()
    except OSError:
        return []


def cgroup_cores(root="/sys/fs/cgroup", proc="/proc/self/cgroup"):
    """The CPU quota in cores (2.5 for --cpus 2.5), or None without one."""
    limits = []
    for d in cgroup_dirs(root, proc):
        w = read_words(os.path.join(d, "cpu.max"))
        if len(w) == 2 and w[0] != "max":
            limits.append(int(w[0]) / int(w[1]))
    quota = read_words(os.path.join(root, "cpu/cpu.cfs_quota_us"))  # v1
    period = read_words(os.path.join(root, "cpu/cpu.cfs_period_us"))
    if quota and period and int(quota[0]) > 0:
        limits.append(int(quota[0]) / int(period[0]))
    return min(limits) if limits else None


def cgroup_memory(root="/sys/fs/cgroup", proc="/proc/self/cgroup"):
    """The memory limit in bytes, or None without one."""
    limits = []
    for path in [os.path.join(d, "memory.max") for d in cgroup_dirs(root, proc)] + [
            os.path.join(root, "memory/memory.limit_in_bytes")]:
        w = read_words(path)
        if w and w[0].isdigit() and int(w[0]) < 1 << 60:  # (v1 writes "none" as a number near 2^63)
            limits.append(int(w[0]))
    return min(limits) if limits else None


def usable_cores():
    cores = float(len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1)
    quota = cgroup_cores() if sys.platform == "linux" else None
    return min(cores, quota) if quota else cores


def sysctl(name):
    return subprocess.run(["sysctl", "-n", name], capture_output=True, text=True).stdout.strip()


def machine():
    m = {"os": platform.system(), "arch": platform.machine(), "cores_host": os.cpu_count(), "cores": usable_cores()}
    if os.name == "nt":
        import capacity
        m["cpu"], memory = platform.processor(), capacity.machine().memory
    elif sys.platform == "darwin":
        m["cpu"], memory = sysctl("machdep.cpu.brand_string"), int(sysctl("hw.memsize") or 0)
        fast = sysctl("hw.perflevel0.physicalcpu")
        if fast and int(fast) != m["cores_host"]:
            m["cores_fast"] = int(fast)  # Apple's efficiency cores take more CPU-seconds for the same work
    else:
        memory = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
        memory = min(memory, cgroup_memory() or memory)
        try:
            with open("/proc/cpuinfo") as f:
                m["cpu"] = next((line.split(":", 1)[1].strip() for line in f if line.startswith("model name")), "")
        except OSError:
            m["cpu"] = ""
        if not m["cpu"]:  # arm64 kernels write no model name there
            try:
                out = subprocess.run(["lscpu"], capture_output=True, text=True, env={**os.environ, "LC_ALL": "C"}).stdout
            except OSError:
                out = ""
            m["cpu"] = next((x.split(":", 1)[1].strip() for x in out.splitlines() if x.startswith("Model name")), "")
    m["memory_mb"] = memory // MB if memory is not None else None
    return m


def machine_text(m):
    cores = f"{m['cores']:g} cores"
    if m.get("cores_fast"):
        cores += f" ({m['cores_fast']} of them performance cores)"
    if m["cores"] != m["cores_host"]:
        cores += f" usable of the host's {m['cores_host']}"
    ram = f", {m['memory_mb'] / 1024:.0f} GB" if m["memory_mb"] is not None else ""
    return f"{m['os']} {m['arch']}, {m.get('cpu') or 'unknown CPU'}, {cores}{ram}"


def stat_busy(text):
    """/proc/stat -> (busy seconds since boot, CPUs): user, nice, system, irq and softirq, without idle, iowait, steal."""
    lines = text.splitlines()
    v = [int(x) for x in lines[0].split()[1:]]
    busy = v[0] + v[1] + v[2] + v[5] + v[6]
    return busy / 100, sum(1 for line in lines if line.startswith("cpu") and line[3:4].isdigit())


def machine_busy():
    """Seconds all of this machine's CPUs have been busy since boot, or None when that cannot be read."""
    if sys.platform == "linux":
        try:
            with open("/proc/stat") as f:
                return stat_busy(f.read())[0]
        except (OSError, IndexError, ValueError):
            return None
    try:  # host_statistics(HOST_CPU_LOAD_INFO): user, system, idle and nice ticks over all CPUs
        lib = ctypes.CDLL(None)
        ticks, count = (ctypes.c_uint32 * 4)(), ctypes.c_uint32(4)
        if lib.host_statistics(lib.mach_host_self(), 3, ticks, ctypes.byref(count)):
            return None
        return (ticks[0] + ticks[1] + ticks[3]) / os.sysconf("SC_CLK_TCK")
    except (AttributeError, OSError, ValueError):
        return None


# --- one run ---------------------------------------------------------------------------------------------------------

def container_command(apksim):
    """(words, index of `run`) when --apksim starts containers, else None."""
    words = shlex.split(apksim or "")
    for i, w in enumerate(words):
        if os.path.basename(w) in ("docker", "podman", "nerdctl"):
            run = next((j for j in range(i + 1, len(words)) if words[j] == "run"), None)
            return (words, run) if run is not None else None
    return None


def engine_busy(words, run):
    """(busy seconds, CPUs) of the machine the containers run on: /proc/stat is the whole kernel's, also in one."""
    if sys.platform == "linux":
        with open("/proc/stat") as f:
            return stat_busy(f.read())
    r = subprocess.run(words[:run + 1] + ["--entrypoint", "cat"] + words[run + 1:] + ["/proc/stat"],
                       capture_output=True, text=True)
    try:
        return stat_busy(r.stdout)
    except (IndexError, ValueError):
        print(f"throughput.py: no CPU time of the containers: {r.stderr.strip()[-300:]}", file=sys.stderr)
        return None


def processes():
    """{pid: (parent, resident MB, name)} of every process, without `ps` on Linux (the image has none)."""
    out = {}
    if sys.platform == "linux":
        page = os.sysconf("SC_PAGE_SIZE") / MB
        for pid in os.listdir("/proc"):
            if pid.isdigit():
                try:
                    with open(f"/proc/{pid}/stat") as f:
                        head, _, tail = f.read().rpartition(")")  # (a process's name may hold spaces and brackets)
                    w = tail.split()
                    out[int(pid)] = (int(w[1]), int(w[21]) * page, head.partition("(")[2])
                except (OSError, IndexError, ValueError):
                    pass
        return out
    for line in subprocess.run(["ps", "-axo", "pid=,ppid=,rss=,comm="], capture_output=True, text=True).stdout.splitlines():
        w = line.split(None, 3)
        if len(w) >= 3:
            out[int(w[0])] = (int(w[1]), int(w[2]) / 1024, os.path.basename(w[3]) if len(w) > 3 else "")
    return out


def private_mb(pid):
    """What the process does not share: its physical footprint (macOS) or its anonymous memory, swapped
    out or not (Linux); 0 once gone."""
    if sys.platform == "linux":
        try:
            with open(f"/proc/{pid}/status") as f:
                return sum(int(line.split()[1]) for line in f if line.startswith(("RssAnon:", "VmSwap:"))) / 1024
        except OSError:
            return 0.0
    info = (ctypes.c_uint64 * 12)()  # rusage_info_v0: a 16-byte uuid, then 8 counters of which the 8th is the footprint
    try:
        if ctypes.CDLL(None).proc_pid_rusage(pid, 0, info):
            return 0.0
    except AttributeError:
        return 0.0
    return info[9] / MB


def tree(procs, roots):
    """The PIDs of [roots] and every process under them."""
    children = {}
    for pid, (parent, _, _) in procs.items():
        children.setdefault(parent, []).append(pid)
    keep, todo = set(), [r for r in roots if r in procs]
    while todo:
        pid = todo.pop()
        if pid not in keep:
            keep.add(pid)
            todo += children.get(pid, ())
    return keep


class Sampler(threading.Thread):
    """The peak memory of a process and everything under it (and, for containers on Linux, of the containers started
    since), every [interval] seconds."""

    def __init__(self, pid, containers, interval=0.5):
        super().__init__(daemon=True)
        self.pid, self.containers, self.interval = pid, containers, interval
        self.before = self.shims(processes()) if containers else set()
        self.peak = {"rss_mb": 0.0, "private_mb": 0.0, "largest_mb": 0.0, "processes": 0}
        self.over = threading.Event()

    @staticmethod
    def shims(procs):
        return {p for p, (_, _, name) in procs.items() if name.startswith(("containerd-shim", "conmon"))}

    def run(self):
        while not self.over.wait(self.interval):
            procs = processes()
            roots = [self.pid] + (sorted(self.shims(procs) - self.before) if self.containers else [])
            pids = tree(procs, roots)
            resident, private = [procs[p][1] for p in pids], [private_mb(p) for p in pids]
            for key, value in (("rss_mb", sum(resident)), ("largest_mb", max(private, default=0)),
                               ("processes", sum(1 for s in private if s > BIG_MB)), ("private_mb", sum(private))):
                self.peak[key] = max(self.peak[key], value)


def outcome(c):
    if c.find("failure") is not None or c.find("error") is not None:
        return "failed"
    return "skipped" if c.find("skipped") is not None else "passed"


def report_cases(path):
    """Only instrument.py's two JUnit shapes. Compare suite names as well as repeated test names."""
    root = ET.parse(path).getroot()
    suites = [root] if root.tag == "testsuite" else root.findall("testsuite")
    if root.tag not in ("testsuite", "testsuites") or not suites:
        raise ValueError("expected an instrument.py report")
    cases = Counter()
    for suite in suites:
        name = suite.get("name", "")
        tests = suite.findall("testcase")
        if not tests or int(suite.get("tests", "-1")) != len(tests):
            raise ValueError(f"{name}: empty or incomplete suite")
        if int(suite.get("failures", "0")) or int(suite.get("errors", "0")):
            raise ValueError(f"{name}: failed suite")
        for c in tests:
            cls, method, status = c.get("classname"), c.get("name"), outcome(c)
            if not cls or not method or status == "failed":
                raise ValueError(f"{name}: failed or unnamed test {cls}#{method}")
            if c.find("properties/property[@name='apksim.retried']") is not None:
                raise ValueError(f"{name}: retried {cls}#{method}")
            cases[name, cls, method, status] += 1
    if int(root.get("tests", "-1")) != sum(cases.values()):
        raise ValueError("incomplete report")
    return cases


def compare_xml(paths):
    baseline = None
    different = False
    for path in paths:
        try:
            cases = report_cases(path)
        except (OSError, ValueError, ET.ParseError) as e:
            sys.exit(f"{path}: {e}")
        if baseline is None:
            baseline = cases
        elif cases == baseline:
            print(f"{path}: matched all {sum(cases.values())} outcomes in {paths[0]}")
        else:
            different = True
            for what, changed in (("missing", baseline - cases), ("extra", cases - baseline)):
                for (name, cls, method, status), n in sorted(changed.items()):
                    print(f"{path}: {what} {n} x {name} {cls}#{method} ({status})", file=sys.stderr)
    if different:
        sys.exit(1)


def read_xml(path):
    """(tests, {Class#method: "failed" | "skipped"} of those that did not pass, the 10 longest [[test, seconds]...],
    {Class#method: first failure} of those that failed in a shared process and ran again alone, however that ended,
    and a digest of the test identities and results, including repeats but independent of order)."""
    outcomes = []
    tests, other, times, retried = 0, {}, [], {}
    for c in ET.parse(path).iter("testcase"):
        cls, name = c.get("classname") or "", c.get("name") or ""
        test = f"{cls}#{name}"
        status = outcome(c)
        outcomes.append((cls, name, status))
        if status != "passed":
            other[test] = status
        if cls.startswith("(") or (name in ("", "null") and status == "failed"):
            continue  # a process's own entry ("(run)") or a class's (@BeforeClass): a failure, but no test
        tests += 1
        prop = {p.get("name"): p.get("value") for p in c.iter("property")}
        if "apksim.retried" in prop:
            retried[test] = (prop.get("apksim.shared_failure") or "")[:300]
        if c.get("time"):
            sec = float(c.get("time"))
            if "apksim.startup_seconds" in prop and "apksim.group_tests" not in prop:
                # alone in its process: the time is the process's, so without its start-up and exit
                sec = max(0.0, sec - float(prop["apksim.startup_seconds"]) - float(prop["apksim.exit_seconds"]))
            times.append([test, round(sec, 3)])
    digest = hashlib.sha256(json.dumps(sorted(outcomes)).encode()).hexdigest()
    return tests, other, sorted(times, key=lambda t: -t[1])[:10], retried, digest


def measure(spec):
    """Runs spec["cmd"] (an instrument.py run writing spec["xml"]) and returns what it took. In a process of its own
    (throughput.py --measure, under --wrap), whose clock starts when the wrapper lets it run. A signal is passed on to instrument.py, which ends its test processes,
    and this process then ends with the signal's status."""
    if os.name == "nt":
        return measure_windows(spec)
    child, stopped = [], []

    def stop(sig, _):
        stopped.append(sig)
        for pid in child:
            signal_to(pid)
    for sig in STOPS:
        signal.signal(sig, stop)
    save(os.getpid(), spec["pid"])  # (after the handlers: from here on a signal to this process ends everything)
    containers = container_command(spec["apksim"])
    with open(spec["log"], "w") as log:
        load = os.getloadavg()[0]
        engine = engine_busy(*containers) if containers else None
        busy, t0 = machine_busy(), time.monotonic()
        # A warm-up or another arm must not change a worker's plan. Explicit --timings XML still works.
        p = subprocess.Popen(spec["cmd"], stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                             env=dict(os.environ, APKSIM_TIMINGS="off"))
        child.append(p.pid)
        if stopped:  # before there was a process to pass it to
            signal_to(p.pid)
        sampler = Sampler(p.pid, bool(containers) and sys.platform == "linux")
        sampler.start()
        _, status, ru = os.wait4(p.pid, 0)
        child.clear()
        wall, after = time.monotonic() - t0, machine_busy()
        p.returncode = os.waitstatus_to_exitcode(status)
        sampler.over.set()
        sampler.join()
    if stopped:
        sys.exit(128 + stopped[0])
    cores, cpu = usable_cores(), ru.ru_utime + ru.ru_stime
    others = None if busy is None or after is None else max(0.0, (after - busy - cpu) / wall)
    if containers:
        end = engine_busy(*containers) if engine else None
        cpu, others = (end[0] - engine[0], None) if end else (None, others)
        cores = min(cores, end[1]) if end and sys.platform == "linux" else end[1] if end else cores
    out = {"wall_s": round(wall, 2), "cpu_s": None if cpu is None else round(cpu, 2), "cores": cores,
           "others_cores": None if others is None else round(others, 2), "status": p.returncode,
           "load_before": round(load, 1), "load_after": round(os.getloadavg()[0], 1)}
    if containers and sys.platform != "linux":
        out.update(rss_mb=None, private_mb=None, largest_mb=None, processes=None)
    else:
        out.update({k: round(v) for k, v in sampler.peak.items()})
    return results(spec, out)


def windows_job(kernel):
    """A new unnamed job per run. Never query a null job handle: that would measure the host's enclosing job."""
    from ctypes import c_size_t, c_uint32, c_uint64

    class ExtendedLimits(ctypes.Structure):  # JOBOBJECT_EXTENDED_LIMIT_INFORMATION
        _fields_ = [("times", c_uint64 * 2), ("flags", c_uint32), ("working_set", c_size_t * 2),
                    ("active", c_uint32), ("affinity", c_size_t), ("classes", c_uint32 * 2),
                    ("io", c_uint64 * 6), ("limits", c_size_t * 2), ("peak_process", c_size_t), ("peak_job", c_size_t)]

    kernel.CreateJobObjectW.restype = ctypes.c_void_p
    job = ctypes.c_void_p(kernel.CreateJobObjectW(None, None))
    limits = ExtendedLimits(flags=0x2000)  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: no orphan JVM on interruption
    if job and not kernel.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
        kernel.CloseHandle(job)
        job = None
    return job, limits


def windows_run(cmd, env, null, log, out):
    """Popen closes the primary thread handle. Keep it to assign the runner before it can start even its first JVM."""
    try:
        import _winapi, msvcrt
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        job, limits = windows_job(kernel)
    except (AttributeError, ImportError, OSError):
        job = None
    if not job:
        return subprocess.run(cmd, stdin=null, stdout=log, stderr=subprocess.STDOUT, env=env).returncode
    try:
        handles = [msvcrt.get_osfhandle(f.fileno()) for f in (null, log)]
        for h in handles:
            os.set_handle_inheritable(h, True)
        si = subprocess.STARTUPINFO(dwFlags=subprocess.STARTF_USESTDHANDLES, hStdInput=handles[0],
                                    hStdOutput=handles[1], hStdError=handles[1], lpAttributeList={"handle_list": handles})
        process, thread, _, _ = _winapi.CreateProcess(None, subprocess.list2cmdline(cmd), None, None, True,
                                                     4, env, None, si)  # CREATE_SUSPENDED
        try:
            assigned = kernel.AssignProcessToJobObject(job, ctypes.c_void_p(process))
            if kernel.ResumeThread(ctypes.c_void_p(thread)) == -1:
                raise ctypes.WinError(ctypes.get_last_error())
            _winapi.WaitForSingleObject(process, _winapi.INFINITE)
            status = _winapi.GetExitCodeProcess(process)
        except BaseException:
            try:
                _winapi.TerminateProcess(process, 1)
            except OSError:
                pass  # Ctrl-C can already have stopped the child. Preserve the original exception.
            raise
        finally:
            _winapi.CloseHandle(thread)
            _winapi.CloseHandle(process)
        if assigned:  # An enclosing job may forbid nesting. Still run once, leaving missing counters blank.
            times = (ctypes.c_uint64 * 6)()  # BasicAccountingInformation starts with user and kernel 100 ns ticks
            if kernel.QueryInformationJobObject(job, 1, times, ctypes.sizeof(times), None):
                out["cpu_s"] = round((times[0] + times[1]) / 10_000_000, 3)
            if kernel.QueryInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits), None):
                out.update(private_mb=round(limits.peak_job / MB), largest_mb=round(limits.peak_process / MB))
        return status
    finally:
        kernel.CloseHandle(job)


def measure_windows(spec):
    out = dict(cores=usable_cores(), cpu_s=None, others_cores=None, rss_mb=None, private_mb=None, largest_mb=None,
               processes=None, load_before=None, load_after=None)
    with open(os.devnull, "rb") as null, open(spec["log"], "wb") as log:
        start = time.monotonic()
        out["status"] = windows_run(spec["cmd"], dict(os.environ, APKSIM_TIMINGS="off"), null, log, out)
        out["wall_s"] = round(time.monotonic() - start, 3)
    return results(spec, out)


def results(spec, out):
    try:
        out["tests"], out["not_passed"], out["longest"], out["retried"], out["outcomes_sha256"] = read_xml(spec["xml"])
        if not out["tests"]:
            out["error"] = f"no test ran (instrument.py exited with {out['status']}): {', '.join(out['not_passed']) or 'none found'}"
    except (OSError, ET.ParseError) as e:
        out["error"] = f"no results (instrument.py exited with {out['status']}): {e}"
    return out


def signal_to(pid):
    try:
        os.kill(pid, signal.SIGTERM)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def run_measurer(cmd, pid_file):
    """Runs [cmd], a measure() process under its wrapper, and returns its exit status. On a signal the measuring process
    gets it, not the wrapper (which would end and leave the run behind); before there is one (the wrapper waits for its
    lock), the wrapper and all under it do. This process then exits, once the run's processes have."""
    stopped, p = [], None

    def measurer():
        try:
            with open(pid_file) as f:
                return json.load(f)
        except (OSError, ValueError):
            return None

    def forward():
        pid = measurer()
        for q in [pid] if pid else tree(processes(), [p.pid]):
            signal_to(q)

    def stop(sig, _):
        stopped.append(sig)
        if p and len(stopped) == 1:
            forward()
    before = [(sig, signal.signal(sig, stop)) for sig in STOPS]
    p = subprocess.Popen(cmd)
    if stopped:
        forward()
    p.wait()
    if stopped:  # a wrapper may have got the signal too (Ctrl-C) and have ended before the measuring process
        end = time.monotonic() + 15
        while measurer() and signal_to(measurer()) and time.monotonic() < end:
            time.sleep(0.2)
        sys.exit(128 + stopped[0])
    for sig, handler in before:
        signal.signal(sig, handler)
    return p.returncode


# --- arms ------------------------------------------------------------------------------------------------------------

def sizes(family, cores):
    """The built-in concurrencies of a family on a machine of [cores]."""
    c = max(1, int(cores))
    if family in ("shards", "workers"):
        n = {2, 3, 4, (c + 1) // 2, 2 * c // 3, c} | ({c + c // 2} if c <= 8 else set())
        return sorted(x for x in n if 2 <= x <= max(4, c + c // 2))
    return sorted({max(1, x) for x in (c // 3, c // 2, (2 * c + 1) // 3)})


def parse_arms(names, own, cores):
    """--arms' words and --arm's NAME=OPTIONS -> [(name, options as a list)], in order, each name once."""
    out = {}
    for word in names.replace(",", " ").split():
        family, sep, n = word.partition("-")
        if word == "one":
            out[word] = []
        elif family in FAMILIES and (not sep or n == "auto" or n.isdigit() and int(n) > 0):
            for k in [n] if n else sizes(family, cores):
                out[f"{family}-{k}"] = shlex.split(FAMILIES[family].format(n=k))
        else:
            sys.exit(f"throughput.py: no arm {word!r}: one, {', '.join(f'{f}[-N|-auto]' for f in FAMILIES)}, or --arm NAME=OPTIONS")
    for text in own:
        name, eq, options = text.partition("=")
        if not eq or not name.strip() or name.strip() in out:
            sys.exit(f"throughput.py: --arm {text!r}: NAME=OPTIONS, each name once")
        out[name.strip()] = shlex.split(options)
    if not out:
        sys.exit("throughput.py: no arms")
    return list(out.items())


def split_options(words):
    """instrument.py's own options and, after `--`, apksim's."""
    return (words[:words.index("--")], words[words.index("--") + 1:]) if "--" in words else (words, [])


def command(app, test, arm, shared, apksim, xml):
    """(the instrument.py command of an arm, the --apksim in force)."""
    script = os.path.join(HERE, "instrument.py")
    if arm and arm[0].endswith("instrument.py"):
        script, arm = arm[0], arm[1:]
    (mine, mine_apksim), (all_, all_apksim) = split_options(arm), split_options(shared)
    options = mine + all_
    if apksim and "--apksim" not in options:
        options = ["--apksim", apksim] + options
    given = options[options.index("--apksim") + 1] if "--apksim" in options[:-1] else None
    tail = mine_apksim + all_apksim
    return [sys.executable, script, app, test, "--xml", xml, *options] + (["--"] + tail if tail else []), given


# --- results ---------------------------------------------------------------------------------------------------------

def med(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def summarise(doc):
    """--json's document -> its "summary": one entry per arm, in order."""
    out, whole = {}, max((r["tests"] for r in doc["runs"] if "error" not in r), default=0)
    baseline = next(iter(doc["arms"]))
    expected = next((r.get("outcomes_sha256") for r in doc["runs"] if r["arm"] == baseline and "error" not in r), None)
    for arm in doc["arms"]:
        all_runs = [r for r in doc["runs"] if r["arm"] == arm]
        runs = [r for r in all_runs if "error" not in r]
        if not runs:
            out[arm] = {"runs": 0, "left_out": "no results"}
            continue
        cores = runs[0]["cores"]

        def each(f):
            return med([f(r) for r in runs])
        out[arm] = {
            "runs": len(runs), "tests": med([r["tests"] for r in runs]),
            "wall_s": each(lambda r: r["wall_s"]), "wall_min": min(r["wall_s"] for r in runs),
            "wall_max": max(r["wall_s"] for r in runs),
            "tests_per_min": each(lambda r: 60 * r["tests"] / r["wall_s"]),
            "cpu_s": each(lambda r: r["cpu_s"]),
            "cpu_s_per_test": each(lambda r: r["cpu_s"] / r["tests"] if r["tests"] and r["cpu_s"] is not None else None),
            "cores_busy": each(lambda r: None if r["cpu_s"] is None else r["cpu_s"] / r["wall_s"]), "cores": cores,
            "rss_mb": each(lambda r: r["rss_mb"]), "private_mb": each(lambda r: r["private_mb"]),
            "largest_mb": each(lambda r: r["largest_mb"]), "processes": each(lambda r: r["processes"]),
            "failed": [sum(1 for s in r["not_passed"].values() if s == "failed") for r in runs],
            "skipped": [sum(1 for s in r["not_passed"].values() if s == "skipped") for r in runs],
            "retried": [len(r["retried"]) for r in runs if "retried" in r],  # (older files have no count)
            "others_cores": each(lambda r: r["others_cores"]),
        }
        # Why the arm's times are not the whole suite's, if they are not: notes() recommends no such arm.
        dead = sum(1 for r in runs if any(t.startswith("(") for t in r["not_passed"]))
        fewest = min(r["tests"] for r in runs)
        why = ([f"{len(all_runs) - len(runs)} of {len(all_runs)} runs gave no results"] if len(runs) < len(all_runs) else []) \
            + ([f"a process did not finish in {dead} of {len(runs)} runs"] if dead else []) \
            + ([f"ran {fewest:g} of {whole:g} tests"] if fewest < whole else [])
        if any(r["status"] or "failed" in r["not_passed"].values() for r in runs):
            why.append("failed tests or nonzero exit")
        if any(r.get("retried") for r in runs):
            why.append("retried tests")
        if not all(r.get("outcomes_sha256") for r in runs):
            why.append("older results without test identities")
        elif expected and any(r["outcomes_sha256"] != expected for r in runs):
            why.append(f"test names or outcomes differ from {baseline}'s first run")
        if why:
            out[arm]["left_out"] = ", ".join(why)
    if out[baseline].get("left_out"):
        for stats in out.values():
            stats.setdefault("left_out", f"no reliable baseline from {baseline}")
    return out


def span(values):
    return f"{min(values)}" if min(values) == max(values) else f"{min(values)}-{max(values)}"


HEADS = ["arm", "wall s (range)", "tests/min", "CPU-s", "CPU-s/test", "cores busy", "peak rss/private GB", "processes",
         "failed", "retried", "skipped", "others"]


def seconds(n):
    return f"{n:.2f}" if n < 10 else f"{n:.0f}"


def cpu_seconds(n):
    if n is None:
        return "-"
    return seconds(n) if os.name == "nt" else f"{n:.0f}"


def rows(summary):
    def num(v, form, scale=1):
        return "-" if v is None else format(v / scale, form)
    for arm, s in summary.items():
        if not s["runs"]:
            yield [arm, "no results"] + ["-"] * (len(HEADS) - 2)
            continue
        busy = "-" if s["cores_busy"] is None else f"{s['cores_busy']:.1f} ({100 * s['cores_busy'] / s['cores']:.0f}%)"
        yield [arm, f"{seconds(s['wall_s'])} ({seconds(s['wall_min'])}-{seconds(s['wall_max'])})", num(s["tests_per_min"], ".0f"),
               cpu_seconds(s["cpu_s"]), num(s["cpu_s_per_test"], ".3f"), busy,
               f"{num(s['rss_mb'], '.1f', 1024)} / {num(s['private_mb'], '.1f', 1024)}", num(s["processes"], ".0f"),
               span(s["failed"]), span(s["retried"]) if s["retried"] else "-", span(s["skipped"]), num(s["others_cores"], ".1f")]


def differences(doc):
    """Lines naming the tests an arm ended differently from the first arm (in any of its runs), and those that did not
    end alike in every run of the first arm itself. A test that only passed when it ran again alone did not just pass."""
    def ends(r):
        return dict({t: f"failed beside others, {r['not_passed'].get(t, 'passed')} alone" for t in r.get("retried", ())
                     if r["not_passed"].get(t) != "failed"},
                    **{t: s for t, s in r["not_passed"].items() if t not in r.get("retried", ()) or s == "failed"})
    arms = list(doc["arms"])
    runs = {arm: [ends(r) for r in doc["runs"] if r["arm"] == arm and "error" not in r] for arm in arms}
    base, seen = {}, {}
    for got in runs[arms[0]]:
        for t in got:
            base.setdefault(t, got[t])
    for arm in arms if runs[arms[0]] else []:
        for got in runs[arm]:
            for t in set(got) | set(base):
                was, now = base.get(t, "passed"), got.get(t, "passed")
                if was != now:
                    where = seen.setdefault((t, was, now), {})
                    where[arm] = where.get(arm, 0) + 1
    return [f"{t} {was} -> {now}: "
            + ", ".join(arm + (f" ({n} of {len(runs[arm])} runs)" if n < len(runs[arm]) else "") for arm, n in where.items())
            for (t, was, now), where in sorted(seen.items())]


def notes(doc, summary):
    """What the table says in words: the floor, and the arm to choose."""
    out, tops = [], [dict(r["longest"]) for r in doc["runs"] if r.get("longest")]
    if tops:
        # Each test's quickest run; one not among a run's ten longest took at most the tenth's time there.
        least = {t: min(top.get(t, min(top.values())) for top in tops) for t in set().union(*tops)}
        t = max(sorted(least), key=least.get)
        out.append(f"longest single test: {least[t]:.1f} s at its quickest ({t}): no run can be shorter")
    good = {a: s for a, s in summary.items() if not s.get("left_out")}
    if len(good) > 1:
        fast = min(good, key=lambda a: good[a]["wall_s"])
        near = [a for a in good if good[a]["wall_s"] <= 1.1 * good[fast]["wall_s"] and good[a]["cpu_s"] is not None]
        line = f"fastest: {fast} ({seconds(good[fast]['wall_s'])} s)"
        if near:
            cheap = min(near, key=lambda a: good[a]["cpu_s"])
            line += (f"; least CPU within 10% of it: {cheap} ({seconds(good[cheap]['wall_s'])} s, "
                     f"{cpu_seconds(good[cheap]['cpu_s'])} CPU-s)" if cheap != fast else ", and the least CPU within 10% of it")
        out.append(line)
    elif len(good) == 1 and len(summary) > 1:
        out.append(f"only {next(iter(good))} matched the baseline without failures or retries")
    out += [f"{a} is not compared with the others: {s['left_out']}" for a, s in summary.items() if s.get("left_out")]
    if doc.get("warm_up") and "error" not in doc["warm_up"]:
        w = doc["warm_up"]
        out.append(f"the unmeasured first run (one process): {seconds(w['wall_s'])} s"
                   + (f", {cpu_seconds(w['cpu_s'])} CPU-s" if w["cpu_s"] is not None else ""))
    loads = [x for r in doc["runs"] for x in (r["load_before"], r["load_after"]) if x is not None]
    if loads:
        out.append(f"load average at the runs' starts and ends: {min(loads):.1f}-{max(loads):.1f}")
    return out


def text_table(summary):
    table = [HEADS] + list(rows(summary))
    widths = [max(len(r[i]) for r in table) for i in range(len(HEADS))]
    return "\n".join("  ".join(v.ljust(w) if i == 0 else v.rjust(w) for i, (v, w) in enumerate(zip(r, widths)))
                     for r in table)


def markdown(doc, summary):
    tests = med([s["tests"] for s in summary.values() if s["runs"]])
    out = [f"{machine_text(doc['machine'])}; {tests or 0:.0f} tests, medians of "
           f"{span([s['runs'] for s in summary.values()])} runs.", "",
           "| " + " | ".join(HEADS) + " |", "|" + "---|" * len(HEADS)]
    out += ["| " + " | ".join([f"`{r[0]}`"] + r[1:]) + " |" for r in rows(summary)]
    out += [""] + [f"- {n}" for n in notes(doc, summary)]
    diff = differences(doc)
    if diff:
        out += ["", f"Tests that ended differently from `{next(iter(doc['arms']))}`'s:", ""] + [f"- {d}" for d in diff]
    return "\n".join(out) + "\n"


def show(doc, markdown_file=None, others=None):
    doc = quiet(doc, others)
    summary = doc["summary"] = summarise(doc)
    print(f"\n{machine_text(doc['machine'])}\n{text_table(summary)}\n" + "\n".join(notes(doc, summary)))
    diff = differences(doc)
    if diff:
        print(f"ended differently from {next(iter(doc['arms']))}'s:\n  " + "\n  ".join(diff))
    if markdown_file:
        with open(markdown_file, "a") as f:  # (appended to: a CI job's summary)
            f.write(markdown(doc, summary))


def quiet(doc, limit):
    """[doc] without the runs beside which the rest of the machine used more than [limit] cores."""
    keep = [r for r in doc["runs"] if limit is None or (r.get("others_cores") or 0) <= limit]
    if len(keep) < len(doc["runs"]):
        print(f"left out {len(doc['runs']) - len(keep)} of {len(doc['runs'])} runs: the rest of the machine used more than "
              f"{limit:g} cores meanwhile")
    return dict(doc, runs=keep)


def merged(files):
    """One document of several --json files (the same suite and machine): their arms and runs pooled."""
    doc = None
    for path in files:
        with open(path) as f:
            d = json.load(f)
        if doc is None:
            doc = d
            continue
        if d["machine"] != doc["machine"] or d["test"] != doc["test"]:
            sys.exit(f"throughput.py: {path} is another machine's or suite's")
        for name, options in d["arms"].items():
            if doc["arms"].setdefault(name, options) != options:
                sys.exit(f"throughput.py: {path}: the arm {name} has other options there")
        doc["runs"] += d["runs"]
    return doc


def save(doc, path):
    tmp = f"{path}.{os.getpid()}"
    with open(tmp, "w") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    os.replace(tmp, path)


def main():
    argv, shared = split_options(sys.argv[1:])
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("app", nargs="?")
    ap.add_argument("test", nargs="?")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--arms")
    ap.add_argument("--arm", action="append", default=[], metavar="NAME=OPTIONS")
    ap.add_argument("--apksim", metavar="CMD", help="instrument.py's --apksim for every arm")
    ap.add_argument("--wrap", default="", metavar="CMD", help="run every measured run under CMD")
    ap.add_argument("--no-warm-up", action="store_true")
    ap.add_argument("--json", metavar="FILE", help="every run and the summary, written anew after each run")
    ap.add_argument("--markdown", metavar="FILE", help="the table as Markdown, appended to FILE")
    ap.add_argument("--logs", metavar="DIR", help="keep each run's output and JUnit XML here")
    ap.add_argument("--max-others", type=float, metavar="CORES",
                    help="leave runs out of the table beside which the rest of the machine used more than CORES")
    ap.add_argument("--compare-xml", nargs="+", metavar="FILE")
    ap.add_argument("--table", nargs="+", metavar="FILE")
    ap.add_argument("--machine", action="store_true")
    ap.add_argument("--measure", metavar="SPEC", help=argparse.SUPPRESS)  # one run, under --wrap: measure()
    a = ap.parse_args(argv)
    if a.compare_xml:
        if len(a.compare_xml) < 2:
            ap.error("--compare-xml needs a reference and at least one candidate report")
        return compare_xml(a.compare_xml)
    if a.measure:
        with open(a.measure) as f:
            spec = json.load(f)
        save(measure(spec), spec["out"])
        return
    if a.machine:
        print(machine_text(machine()))
        return
    if a.table:
        show(merged(a.table), a.markdown, a.max_others)
        return
    if not a.app or not a.test or a.rounds < 1:
        ap.error("APP.apk and TEST.apk, and at least one round")
    doc = {"format": 1, "machine": machine(), "app": os.path.basename(a.app), "test": os.path.basename(a.test),
           "date": time.strftime("%Y-%m-%d"), "shared_options": shared}
    arms = parse_arms(a.arms if a.arms is not None else "" if a.arm else "one shards groups isolate", a.arm,
                      doc["machine"]["cores"])
    doc.update(arms={name: shlex.join(options) for name, options in arms}, warm_up=None, runs=[])
    if os.name == "nt" and (a.wrap or a.max_others is not None):
        ap.error("--wrap and --max-others require Unix")
    load = f"; load {os.getloadavg()[0]:.1f}" if os.name != "nt" else ""
    print(f"{machine_text(doc['machine'])}{load}\n"
          f"{len(arms)} arms, {a.rounds} rounds: {' '.join(name for name, _ in arms)}", flush=True)
    with tempfile.TemporaryDirectory(prefix="throughput-") as tmp:
        logs = os.path.abspath(a.logs) if a.logs else tmp
        os.makedirs(logs, exist_ok=True)

        def run(name, options, label, wrap):
            stem = os.path.join(logs, f"{label}-{name}".replace(os.sep, "_"))
            if os.path.exists(stem + ".xml"):  # an earlier measurement's: not this run's result
                os.remove(stem + ".xml")
            cmd, apksim = command(a.app, a.test, options, shared, a.apksim, stem + ".xml")
            spec = {"cmd": cmd, "apksim": apksim, "xml": stem + ".xml", "log": stem + ".log",
                    "out": os.path.join(tmp, "out.json"), "pid": os.path.join(tmp, "pid")}
            with open(os.path.join(tmp, "spec.json"), "w") as f:
                json.dump(spec, f)
            for old in (spec["out"], spec["pid"]):
                if os.path.exists(old):
                    os.remove(old)
            status = run_measurer(wrap + [sys.executable, os.path.abspath(__file__), "--measure", f.name], spec["pid"])
            try:
                with open(spec["out"]) as f:
                    got = json.load(f)
            except (OSError, ValueError):
                sys.exit(f"throughput.py: {label} {name}: the measuring process exited with {status} and no result")
            if "error" in got:
                print(f"{label} {name}: {got['error']}", file=sys.stderr)
                with open(spec["log"], errors="replace") as f:
                    sys.stderr.write(f.read()[-2000:])
            else:
                kinds = list(got["not_passed"].values())
                print(f"{label} {name}: {got['wall_s']:.1f} s, "
                      + ("" if got["cpu_s"] is None else f"{cpu_seconds(got['cpu_s'])} CPU-s, ")
                      + f"{got['tests']} tests, {kinds.count('failed')} failed, "
                      + (f"{len(got['retried'])} retried alone, " if got["retried"] else "") + f"{kinds.count('skipped')} skipped"
                      + ("" if got["load_before"] is None else f", load {got['load_before']}-{got['load_after']}")
                      + ("" if got["others_cores"] is None else f", others {got['others_cores']:.1f} cores"), flush=True)
            return got

        wrap = shlex.split(a.wrap)
        # (a container per process keeps no class cache from run to run: nothing to warm)
        if not a.no_warm_up and not container_command(a.apksim):
            doc["warm_up"] = run("one", [], "warm-up", wrap)
        for n in range(a.rounds):
            for name, options in arms if n % 2 == 0 else arms[::-1]:
                doc["runs"].append(dict(arm=name, round=n + 1, **run(name, options, f"round{n + 1}", wrap)))
                if a.json:
                    doc["summary"] = summarise(doc)
                    save(doc, a.json)
    show(doc, a.markdown, a.max_others)
    sys.exit(1 if any("error" in r for r in doc["runs"]) else 0)


if __name__ == "__main__":
    main()
