"""What bounded an instrument.py run: its slots, CPU, memory, the time nothing ran, and one line naming the limit.

instrument.py tells an Account about each process it starts (spawned), each turn a process has in a slot (ran) and each
process it reaps (reaped, with the rusage os.wait4 gave); report() adds them up once the run is over. It only reads what
the kernel already counts: no process is started for it and nothing polls. The machine's own counters (how busy its
cores were, swapping, memory pressure) are read when the run starts and ends and each time a slot frees, which is a
system call on a Mac and a few /proc files on Linux.

What the figures are:
- cores: what this process may use: the machine's, less what the affinity mask or a container's CPU quota takes away.
- slots: -j, the workers, or the shards running here, or one. A slot is busy from a process getting its test (a pooled
  one's hand-over, a cold one's start) to its exit, the listing and a fill of the APKs' caches included; --reap-early frees it at the result. A process
  of --workers has its worker's from its first unit to its exit, or until the next one takes over from it, an
  isolated test's for the length of that test included.
- waiting: the time a slot had work and no process, because APKSIM_JOBS (capacity.py) had none to give it yet. Neither busy
  nor idle (a worker's counts from when there are units): the run had work for it, and more of its own slots would wait too.
- CPU: user + system seconds of every process reaped, pooled ones that got no test too, each counted once. A
  docker client's CPU and memory are not its container's, so with one there are no such figures at all.
- memory: ru_maxrss, a process's peak resident size, and on a Mac its peak footprint too (what Activity Monitor calls
  its memory: pages the system compressed or swapped out still count, so under memory pressure it is the larger one:
  915 MB against 701 measured for one test process). The larger of the two, added up over the processes alive at the
  same moment, is an upper bound of what they held together: the peaks need not coincide, and file pages they share
  (the JVM, the startup cache, the framework) count in each one's resident size.
- tail: from the last moment every slot was busy to the end (docs/parallel.md "What bounded a run").
- floor: the longest test with its process's start-up and exit, after the listing or the fill if there was one.

limit() names the limit only when the figures are clear, and says nothing otherwise: run shorter than 10 s, fewer than
five tests, cores neither busy nor free, a machine whose counters cannot be read.
"""
import functools, os, sys, threading, time
try:
    import ctypes
except ImportError:  # a Python built without it: an error in the account (a warning), not in the run
    ctypes = None

GB = 2 ** 30
MIN_WALL, MIN_TESTS = 10.0, 5  # below these a run is its start-up: no limit is named
BUSY = 0.85  # this share of the cores busy is as good as all of them (a run always has gaps)
GAIN = 0.10  # a limit is worth naming when lifting it could take this share off the wall time


def _read(path):
    try:
        with open(path) as f:
            return f.read()
    except (OSError, UnicodeDecodeError):
        return ""


def _cgroups():
    """The cgroup v2 folders this process is in, the innermost first (in a container usually just /sys/fs/cgroup)."""
    root = "/sys/fs/cgroup"
    path = next((line[3:].strip() for line in _read("/proc/self/cgroup").splitlines() if line.startswith("0::")), None)
    if path is None or not _read(root + "/cgroup.controllers"):
        return []
    out, d = [], os.path.normpath(root + "/" + path.lstrip("/"))
    while d.startswith(root):
        out.append(d)
        d = os.path.dirname(d)
    return out


def usable_cores():
    """(cores, the cgroup folder whose CPU quota sets them or None): the CPUs this process may run on, less a quota."""
    try:
        n = len(os.sched_getaffinity(0))
    except (AttributeError, OSError):
        n = os.cpu_count() or 1
    cores, at = float(n), None
    for d in _cgroups():
        quota = _read(d + "/cpu.max").split()
        if len(quota) == 2 and quota[0].isdigit() and int(quota[0]) / int(quota[1]) < cores:
            cores, at = int(quota[0]) / int(quota[1]), d
    quota, period = (_read(f"/sys/fs/cgroup/cpu/cpu.cfs_{k}_us").strip() for k in ("quota", "period"))  # (cgroup v1)
    if quota.isdigit() and period.isdigit() and int(period) and int(quota) / int(period) < cores:
        cores, at = int(quota) / int(period), None
    return cores, at


def usable_memory():
    """(bytes, the cgroup folder whose limit sets them or None), or (None, None) when the system does not say."""
    try:
        total = os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE")
    except (AttributeError, ValueError, OSError):
        return None, None
    at = None
    for d in _cgroups():
        limit = _read(d + "/memory.max").strip()
        if limit.isdigit() and int(limit) < total:
            total, at = int(limit), d
    limit = _read("/sys/fs/cgroup/memory/memory.limit_in_bytes").strip()
    if limit.isdigit() and int(limit) < total:
        total = int(limit)
    return total, at


class Machine:
    """The whole machine's counters, or those of the cgroup that limits this process: everything that only ever grows,
    so that two readings give what happened between them. A counter that cannot be read is None."""

    def __init__(self):
        self.cores, self.cpu_group = usable_cores()
        self.memory, self.memory_group = usable_memory()
        try:
            self.cpus = {f"cpu{n}" for n in os.sched_getaffinity(0)}  # (/proc/stat's names; a Mac has no affinity)
        except (AttributeError, OSError):
            self.cpus = set()
        self.lib = self.host = None
        if sys.platform == "darwin":
            try:
                self.lib = ctypes.CDLL(None)
                self.lib.mach_host_self.restype = ctypes.c_uint
                self.host = self.lib.mach_host_self()
                size = ctypes.c_ulong()  # (the kernel's pages: a process under Rosetta sees smaller ones)
                self.page = size.value if self.lib.host_page_size(self.host, ctypes.byref(size)) == 0 else 0
            except (OSError, AttributeError):
                self.lib = None

    def cpu(self):
        """_cpu(), or a reading of nothing if the system answers in a way this does not know."""
        try:
            return self._cpu()
        except Exception:
            return time.time(), None, None

    def stress(self):
        """_stress(), or {} likewise."""
        try:
            return self._stress()
        except Exception:
            return {}

    def _cpu(self):
        """(when, CPU seconds the cores this process may use were busy, CPU seconds they had) since some moment in the
        past. Not the whole host's when an affinity mask (docker --cpuset-cpus, taskset) leaves this process fewer: its
        other cores say nothing about these. Nothing under a cgroup v1 quota, whose use is not read."""
        now = time.time()
        if self.lib:
            ticks, n = (ctypes.c_uint * 4)(), ctypes.c_uint(4)  # user, system, idle, nice; hundredths of a second
            if self.lib.host_statistics(self.host, 3, ticks, ctypes.byref(n)) != 0:  # HOST_CPU_LOAD_INFO
                return now, None, None
            return now, (ticks[0] + ticks[1] + ticks[3]) / 100, sum(ticks) / 100
        if self.cpu_group:  # (what the quota counts: every process of the container, other runs in it too)
            for line in _read(self.cpu_group + "/cpu.stat").splitlines():
                if line.startswith("usage_usec "):
                    return now, int(line.split()[1]) / 1e6, None
        if self.cores < len(self.cpus):
            return now, None, None
        rows = [[int(f) for f in line.split()[1:9]] for line in _read("/proc/stat").splitlines() if line.split(" ", 1)[0] in self.cpus]
        if not rows or len(rows) != len(self.cpus):
            return now, None, None
        hz, had = os.sysconf("SC_CLK_TCK"), sum(map(sum, rows))
        return now, (had - sum(sum(v[3:5]) for v in rows)) / hz, had / hz  # (idle and iowait; stolen time is not free)

    def busy_cores(self, a, b):
        """How many cores were busy on average between two cpu() readings, or None."""
        if a[1] is None or b[1] is None or b[0] - a[0] < 1:
            return None
        busy = b[1] - a[1]
        if b[2] is None:
            return max(0.0, busy / (b[0] - a[0]))
        had = b[2] - a[2]
        if had <= 0 or busy < 0:  # (a counter that stands still or went round)
            return None
        return busy / had * (len(self.cpus) or os.cpu_count() or 1)

    def _stress(self):
        """{"swapped": bytes swapped in and out, "stalled": seconds some task waited for memory, "killed": processes
        the kernel ended for want of memory in the cgroup whose limit this process has, "host_killed": the same on the
        whole host, where there is no such limit}, each only where the system counts it."""
        out = {}
        if self.lib and self.page:
            # vm_statistics64: 38 ints; swapins and swapouts are the 64-bit counters at bytes 112 and 120.
            buf, n = (ctypes.c_uint * 64)(), ctypes.c_uint(38)
            if self.lib.host_statistics64(self.host, 4, buf, ctypes.byref(n)) == 0 and n.value >= 32:  # HOST_VM_INFO64
                raw = bytes(buf)
                out["swapped"] = sum(int.from_bytes(raw[i:i + 8], sys.byteorder) for i in (112, 120)) * self.page
            return out
        vm = dict(line.split() for line in _read("/proc/vmstat").splitlines() if len(line.split()) == 2)
        if "pswpin" in vm and "pswpout" in vm:
            out["swapped"] = (int(vm["pswpin"]) + int(vm["pswpout"])) * os.sysconf("SC_PAGE_SIZE")
        events = _read(self.memory_group + "/memory.events") if self.memory_group else ""
        kills = dict(line.split() for line in events.splitlines() if len(line.split()) == 2).get("oom_kill")
        if kills is not None:
            out["killed"] = int(kills)
        elif "oom_kill" in vm:
            out["host_killed"] = int(vm["oom_kill"])
        pressure = (_read(self.memory_group + "/memory.pressure") if self.memory_group else "") or _read("/proc/pressure/memory")
        for line in pressure.splitlines():
            if line.startswith("some ") and "total=" in line:
                out["stalled"] = int(line.split("total=")[1].split()[0]) / 1e6
        return out


class Process:
    def __init__(self, at):
        self.at, self.ended, self.reaped, self.cpu = at, None, False, None
        self.peak = self.footprint = None  # bytes; footprint on a Mac only


class Turn:
    """A process in a slot. tests: {(class, method): [start, end or None]}. listing: it only lists the suite, or fills
    the APKs' caches (--prepare), before the tests."""
    def __init__(self, start, end, tests, listing):
        self.start, self.end, self.tests, self.listing = start, end, tests, listing


def observes(hook):
    """A hook instrument.py calls in the middle of a run: an error in it is kept for the end (Account.error) and gives
    None, so that no process or result is lost to the accounting."""
    @functools.wraps(hook)
    def guarded(self, *args, **kwargs):
        try:
            return hook(self, *args, **kwargs)
        except Exception as e:
            self.error = self.error or f"{type(e).__name__} in {hook.__name__}: {e}"
            return None
    return guarded


class Account:
    """Each process's Process is kept on its Popen (`.account`) and in a list here, never the Popen itself: that holds
    the process's output pipes open until it is collected, and a run of hundreds would be out of file descriptors."""

    def __init__(self):
        self.lock = threading.Lock()
        self.processes, self.turns, self.cpu_marks = [], [], []
        self.waits = []  # (start, end) of each wait for a slot of APKSIM_JOBS
        self.error = None  # the first error in a hook: the run's figures are not to be trusted
        self.containers, self.machine, self.at, self.stress = False, None, None, {}

    def _of(self, p):
        """[p]'s Process, made if it has none. With the lock held."""
        q = getattr(p, "account", None)
        if q is None:
            q = p.account = Process(time.time())
            self.processes.append(q)
        return q

    @observes
    def begin(self, at, containers=False):
        """The run starts at [at]. [containers]: the processes are clients of docker or the like."""
        self.at, self.containers = at, containers
        self.machine = Machine()
        self.stress = self.machine.stress()
        self.cpu_marks.append(self.machine.cpu())

    @observes
    def spawned(self, p):
        with self.lock:
            self._of(p)

    @observes
    def peek(self, p, wait):
        """Before [p] is reaped: on a Mac, notes the peak footprint the kernel keeps for a process that has ended until
        somebody waits for it ([wait]: until it has ended; else only if it has). Nothing elsewhere, nor on any error."""
        lib = self.machine.lib if self.machine and not self.containers else None
        if not lib:
            return
        info, use = (ctypes.c_int * 32)(), (ctypes.c_uint64 * 64)()  # siginfo_t (si_pid is its fourth int), rusage_info_v4
        lib.waitid(1, p.pid, ctypes.byref(info), 0x4 | 0x20 | (0 if wait else 0x1))  # P_PID, WEXITED | WNOWAIT (| WNOHANG)
        if info[3] == p.pid and lib.proc_pid_rusage(p.pid, 4, ctypes.byref(use)) == 0:
            with self.lock:  # ri_lifetime_max_phys_footprint: the 29th counter after the 16-byte UUID
                self._of(p).footprint = use[30]

    @observes
    def reaped(self, p, usage):
        """[p] has been waited for, with [usage] (os.wait4's, or None when something else reaped it first). Its CPU
        seconds, or None when they are not known. A second call for a process changes nothing."""
        with self.lock:
            q = self._of(p)
            if not q.reaped:
                q.reaped, q.ended = True, time.time()
                if usage is not None and not self.containers:
                    q.cpu = usage.ru_utime + usage.ru_stime
                    # (bytes on macOS, KB on Linux, where it also starts at the parent's own size: far below a JVM's)
                    q.peak = usage.ru_maxrss * (1 if sys.platform == "darwin" else 1024)
            return q.cpu

    def cpu(self, p):
        """[p]'s CPU seconds once it has been reaped, or None."""
        with self.lock:
            q = getattr(p, "account", None)
            return q.cpu if q else None

    def peak_mb(self, p):
        """[p]'s peak resident memory in MB once it has been reaped, or None."""
        with self.lock:
            q = getattr(p, "account", None)
            return q.peak / 2 ** 20 if q and q.peak else None

    @observes
    def ran(self, start, end, tests, listing):
        """A process had a slot from [start] to [end]; [tests] as Turn's."""
        turn = Turn(start, end, {t: list(m) for t, m in tests.items()}, listing)
        mark = self.machine.cpu() if self.machine else None
        with self.lock:
            self.turns.append(turn)
            if mark:
                self.cpu_marks.append(mark)

    @observes
    def waited(self, start, end):
        """A slot had work from [start] to [end], and waited for APKSIM_JOBS to let a process run."""
        with self.lock:
            self.waits.append((start, end))

    def figures(self):
        """What report() is made from, as JSON takes it: a suite's of --suites, which the run of them all absorb()s."""
        with self.lock:
            return {"processes": [vars(q) for q in self.processes], "marks": self.cpu_marks, "containers": self.containers,
                    "turns": [[t.start, t.end, [[*k, *m] for k, m in t.tests.items()], t.listing] for t in self.turns],
                    "error": self.error}

    def absorb(self, figures, name):
        """Adds another account's figures() to this one, its tests under [name]. Its waits for a slot are left out: the slots
        here are those it waited for, at work for another suite meanwhile."""
        for f in figures["processes"]:
            q = Process(f["at"])
            vars(q).update(f)
            self.processes.append(q)
        self.cpu_marks += [tuple(m) for m in figures["marks"]]
        self.turns += [Turn(start, end, {(f"{name}: {c}", m): at for c, m, *at in tests}, listing)
                       for start, end, tests, listing in figures["turns"]]
        self.containers, self.error = self.containers or figures["containers"], self.error or figures["error"]

    def report(self, slots, flag, timings=False, at=None, units=None, auto=False, budget=None, kept=False):
        """The run's figures as a dict, or None when no test started. [flag]: what sets the slots ("-j", "--shards",
        "--workers", or None for one process, "--shard" for one shard of several machines', "--replay-worker" for the one
        process of a replay). [timings]: the run was planned by measured times. [kept]: this one's plan the next.
        [units]: how many pieces of work the processes were handed, where that is not one each (--workers). [auto]: `auto` chose [slots]. [budget]: APKSIM_JOBS' (slots, whether `auto`
        chose them), or None."""
        end = time.time() if at is None else at
        with self.lock:
            turns, procs, waits = list(self.turns), list(self.processes), list(self.waits)
            marks = sorted(self.cpu_marks, key=lambda m: m[0])
        runs = [t for t in turns if not t.listing]
        tests = {k for t in runs for k in t.tests}
        if not tests or self.at is None:
            return None
        if self.machine:
            marks.append(self.machine.cpu())
        wall = max(0.001, end - self.at)
        r = {"wall": wall, "slots": slots, "flag": flag, "timings": timings, "tests": len(tests), "processes": len(procs),
             "units": len(runs) if units is None else units, "containers": self.containers,
             "auto": auto, "kept": kept, "budget": budget, "waiting": sum(e - s for s, e in waits)}
        r["cores"] = self.machine.cores if self.machine else float(os.cpu_count() or 1)
        r["busy"] = sum(t.end - t.start for t in turns)
        r["idle"] = max(0.0, slots * wall - r["busy"] - r["waiting"])
        r["first_test"] = max(0.0, min(m[0] for t in runs for m in t.tests.values()) - self.at)
        # Slots busy over time: the most at once, and when all of them last were.
        # (One that waits for APKSIM_JOBS has work: the tail, which is for want of work, has not begun.)
        steps = sorted([(t.start, 1, 1) for t in turns] + [(t.end, -1, -1) for t in turns]
                       + [(s, 1, 0) for s, e in waits if e > s] + [(e, -1, 0) for s, e in waits if e > s], key=lambda x: x[:2])
        now, most, r["most"], full = 0, 0, 0, None
        for when, step, process in steps:
            if now >= slots and step < 0:
                full = when
            now, most = now + step, most + process
            r["most"] = max(r["most"], most)
        # (Slots that were never all busy had nothing left to start from the last start on.)
        tail_at = full if full is not None else max(t.start for t in runs)
        r["tail"] = max(0.0, end - tail_at) if slots > 1 else 0.0
        r["tail_busy"] = sum(max(0.0, e - max(s, tail_at)) for s, e in [(t.start, t.end) for t in turns] + waits) if slots > 1 else 0.0
        r["late"] = sum(1 for t in runs if t.start > tail_at)  # processes started in the tail: retries, mostly
        # The floor: the longest test, with its process's start-up and exit, after whatever came before any test process.
        took, name, turn = max((((m[1] or t.end) - m[0], k, t) for t in runs for k, m in t.tests.items()), key=lambda x: x[0])
        first = min(m[0] for m in turn.tests.values())
        last = max((m[1] or turn.end) for m in turn.tests.values())
        before = min(t.start for t in runs) - self.at
        r["longest"], r["longest_test"] = took, f"{name[0]}#{name[1]}"
        # (Of [before], what went by only waiting for APKSIM_JOBS is no floor of this run's.)
        busy = [(t.start, t.end) for t in turns]
        held = covered(busy + waits, self.at + before) - covered(busy, self.at + before)
        r["floor"] = min(wall, max(0.0, before - held) + max(0.0, first - turn.start) + took + max(0.0, turn.end - last))
        # CPU and memory.
        counted = [q for q in procs if q.cpu is not None]
        if counted and not self.containers:
            r["cpu"], r["uncounted"] = sum(q.cpu for q in counted), len(procs) - len(counted)
            r["cores_busy"] = r["cpu"] / wall
            r["peak"] = max(q.peak for q in counted)
            r["footprint"] = max((q.footprint or 0) for q in counted) or None
            size = {id(q): max(q.peak, q.footprint or 0) for q in counted}
            levels = sorted([(q.at, 1, size[id(q)]) for q in counted] + [(q.ended, 0, -size[id(q)]) for q in counted])
            held = most = 0
            for _, _, change in levels:  # (at the same moment, an end before a start)
                held += change
                most = max(most, held)
            r["together"] = most
        if self.machine:
            r["memory"] = self.machine.memory
            r["machine_busy"] = self.machine.busy_cores(marks[0], marks[-1])
            # The middle: from the first process that could run a test to the tail, as the readings nearest allow.
            head = max([m for m in marks if m[0] <= self.at + before + 0.5] or marks[:1], key=lambda m: m[0])
            stop = min([m for m in marks if m[0] >= tail_at - 0.001] or marks[-1:], key=lambda m: m[0]) if slots > 1 else marks[-1]
            middle = self.machine.busy_cores(head, stop) if stop[0] - head[0] >= 0.5 * wall else None
            r["middle_busy"] = middle if middle is not None else r["machine_busy"]
            now = self.machine.stress()
            r["stress"] = {k: now[k] - v for k, v in self.stress.items() if k in now}
        r["limit"] = limit(r)
        return r


def covered(spans, until):
    """The seconds before [until] that at least one of [spans], (start, end) each, covers."""
    out, seen = 0.0, float("-inf")
    for start, end in sorted(spans):
        end = min(end, until)
        out += max(0.0, end - max(start, seen))
        seen = max(seen, end)
    return out


def more_slots(r):
    """How many slots to try instead of r's, or None: one step (at most double; one process goes to the default -j,
    4 or a third of the cores), by the cores left free, what a slot used of them, and the memory bound."""
    slots, free = r["slots"], BUSY * r["cores"] - r["middle_busy"]
    each = max(0.5, r["cpu"] / max(r["busy"], 0.001))  # cores a busy slot keeps busy, pooled processes' boots included
    n = slots + int(free / each)
    n = min(n, 2 * slots if slots > 1 else max(2, min(4, int(r["cores"]) // 3)))
    if r.get("memory"):  # (the bound is too high rather than too low: this only ever asks for less)
        n = min(n, int(0.8 * r["memory"] / (r["together"] / slots)))
    return n if n > slots else None


def limit(r):
    """(a word, a sentence) naming what kept the run from being shorter, or None when the figures do not say."""
    wall, slots, cores = r["wall"], r["slots"], r["cores"]
    if wall < MIN_WALL or r["tests"] < MIN_TESTS:
        return None
    stress, memory, together = r.get("stress", {}), r.get("memory"), r.get("together")
    large = bool(memory and together and together >= 0.5 * memory)  # else the whole host's counters may be about others
    killed = stress.get("killed") or large and stress.get("host_killed")
    if killed:
        return "memory", (f"memory: the kernel ended {killed} of the machine's processes for want of it"
                          + (f" ({memory / GB:.1f} GB to use)" if memory else "") + "; run fewer at once")
    if large:
        swapped = stress.get("swapped", 0)
        if stress.get("stalled", 0) >= 0.1 * wall or swapped >= max(GB, 20 * 2 ** 20 * wall):
            return "memory", (f"memory: these processes held up to {together / GB:.1f} GB of {memory / GB:.1f} GB and the machine "
                              + (f"swapped {swapped / GB:.1f} GB" if swapped >= GB else
                                 f"waited {stress['stalled']:.0f} s for memory") + " meanwhile; run fewer at once")
    busy, ours = r.get("middle_busy"), r.get("cores_busy")
    known = busy is not None and ours is not None and r.get("uncounted", 0) * 20 <= r["processes"]
    full = known and busy >= BUSY * cores
    if full and ours >= 0.5 * busy:
        if r["flag"] not in ("--workers", "--replay-worker"):
            fewer = " or fewer processes (shards, larger groups)"
        else:  # (as few as there can be, unless some were replaced)
            fewer = " or fewer processes (recycled or isolated less)" if r["processes"] > slots else ""
        return "cpu", (f"CPU-bound: {busy:.1f} of {cores:g} cores were busy while every slot had work, {ours:.1f} with this "
                       f"run; more slots will hardly help, more cores{fewer} will")
    if r["floor"] >= 0.8 * wall:
        return "longest-test", (f"waiting for the longest test: {r['longest_test']} took {r['longest']:.1f} s of the run's "
                                f"{wall:.1f} s, so more slots will hardly help")
    if full:
        return "other-load", (f"CPU-bound by other work: {busy:.1f} of {cores:g} cores were busy, {ours:.1f} of them with this run; "
                              "time it on a quieter machine")
    # What APKSIM_JOBS held back, what evenly filled slots would have saved, what more slots might: the largest is the limit.
    best = None
    free = known and cores - busy >= max(1.5, 0.25 * cores)
    said = f"about {cores - busy:.0f} of {cores:g} cores were free" if free else ""
    budget, chosen = r.get("budget") or (None, False)
    gain = min(r.get("waiting", 0) / slots, wall - r["floor"])
    if budget and gain >= max(3.0, GAIN * wall):
        best = (gain, "budget", f"waiting for APKSIM_JOBS={budget:g}{' (auto)' if chosen else ''}: slots that had work had no "
                f"process for {r['waiting']:.0f} of {slots * wall:.0f} slot-seconds"
                + (f", while {said}; a larger number would use them" if free else ""))
    if slots > 1:
        gain = max(0.0, r["tail"] - r["tail_busy"] / slots)
        if gain >= max(3.0, GAIN * wall):
            shards = r["flag"] == "--shards"
            # Workers even themselves out: only a long unit begun late, and not one put back in the queue, is --timings' to mend.
            order = r["flag"] == "--workers" and not r["timings"] and not r["late"] \
                and min(gain, wall - r["floor"]) >= max(3.0, GAIN * wall)
            text = (f"waiting for the longest shard: for the last {r['tail']:.1f} s some had already finished"
                    + ("" if r["timings"] else "; --timings with this run's --xml evens them out") if shards else
                    f"waiting for the last processes: in the last {r['tail']:.1f} s there were fewer left than slots"
                    + (f" ({r['late']} started then, retries included)" if r["late"] else "")
                    + ("" if not order else "; the next run starts the longest classes first, by this run's times" if r["kept"]
                       else "; --timings with this run's --xml starts the longest classes first"))
            if best is None or gain > best[0]:
                best = (gain, "longest-shard" if shards else "tail", text)
    if known and r["flag"] != "--replay-worker" and r["busy"] >= 0.7 * slots * wall and free:
        n = more_slots(r)
        if n and (r["units"] >= 2 * n or r["flag"] not in ("-j", "--workers", "APKSIM_JOBS")):
            gain = min((wall - r["tail"]) * (1 - slots / n), wall - r["floor"])  # (more slots do not mend the tail)
            if gain >= max(3.0, GAIN * wall) and (best is None or gain > best[0]):
                more = (f" (auto gave {slots}, for tests that compute more)" if r.get("auto") and not (budget and slots >= budget) else "") \
                    + (f", with APKSIM_JOBS={n} or more" if budget and n > budget else "")
                option = f"APKSIM_JOBS={n}" if r["flag"] == "APKSIM_JOBS" else f"{r['flag']} {n}"
                text = (f"too few slots: {said} while this shard ran; this machine can run more of the shards at once"
                        if r["flag"] == "--shard" else
                        f"too few slots: {said} while one process ran; try --shards {n}{more}" if r["flag"] is None else
                        f"too few slots: {said} while {f'all {slots} were' if slots > 1 else 'the one was'} busy; try {option}{more}")
                best = (gain, "slots", text)
    return best and best[1:]


def lines(r):
    """The report as the block instrument.py prints."""
    cores, what = r["cores"], {"-j": " (-j)", "--shards": " (--shards)", "--workers": " (--workers)", "APKSIM_JOBS": " (APKSIM_JOBS)"}.get(r["flag"], "")
    out = ["what bounded this run:",
           f"  slots   {r['slots']}{what} on {cores:g} cores: {r['busy']:.0f} slot-seconds busy, {r['idle']:.0f} idle"
           + (f", {r['waiting']:.0f} waiting for APKSIM_JOBS={r['budget'][0]:g}" if r.get("budget") else "")
           + (f"; never more than {r['most']} at once" if r["most"] < r["slots"] else "")]
    if "cpu" in r:
        busy = r.get("machine_busy")
        out.append(f"  CPU     {r['cpu']:.0f} CPU-s in {r['processes']} process{'' if r['processes'] == 1 else 'es'}, {r['cpu'] / r['tests']:.2f} a test; "
                   f"{r['cores_busy']:.1f} cores busy ({100 * r['cores_busy'] / cores:.0f}%)"
                   + (f", {busy:.1f} with the machine's other work" if busy is not None else "")
                   + (f" ({r['uncounted']} processes not counted)" if r["uncounted"] else ""))
        out.append(f"  memory  {r['peak'] / 2 ** 20:.0f} MB resident in the largest process"
                   + (f" ({r['footprint'] / 2 ** 20:.0f} MB footprint)" if r.get("footprint") else "") + f", at most {r['together'] / GB:.1f} GB together"
                   + (f" of {r['memory'] / GB:.0f} GB" if r.get("memory") else ""))
    out.append(f"  time    {r['first_test']:.1f} s before the first test"
               + (f", {r['tail']:.1f} s at the end without work for every slot" if r["slots"] > 1 else ""))
    out.append(f"  floor   no shorter than {r['floor']:.0f} s: {r['longest_test']} took {r['longest']:.1f} s")
    if r["limit"]:
        out.append(f"  limit   {r['limit'][1]}")
    return out


def properties(r):
    """The report as (name, value) pairs for the JUnit XML's testsuite."""
    out = [("cores", f"{r['cores']:g}"), ("slots", r["slots"]), ("processes", r["processes"]),
           ("wall_seconds", f"{r['wall']:.3f}"), ("slot_seconds_busy", f"{r['busy']:.3f}"),
           ("slot_seconds_idle", f"{r['idle']:.3f}")]
    if r.get("budget"):
        out += [("slot_seconds_waiting", f"{r['waiting']:.3f}"), ("jobs", f"{r['budget'][0]:g}")]
    if "cpu" in r:
        out += [("cpu_seconds", f"{r['cpu']:.3f}"), ("cpu_seconds_per_test", f"{r['cpu'] / r['tests']:.3f}"),
                ("cores_busy", f"{r['cores_busy']:.2f}"), ("peak_rss_mb", f"{r['peak'] / 2 ** 20:.0f}"),
                ("together_mb_max", f"{r['together'] / 2 ** 20:.0f}")]
        if r.get("footprint"):
            out.append(("peak_footprint_mb", f"{r['footprint'] / 2 ** 20:.0f}"))
        if r["uncounted"]:
            out.append(("processes_not_counted", r["uncounted"]))
    if r.get("machine_busy") is not None:
        out.append(("machine_cores_busy", f"{r['machine_busy']:.2f}"))
    if r.get("memory"):
        out.append(("memory_mb", f"{r['memory'] / 2 ** 20:.0f}"))
    out += [("first_test_seconds", f"{r['first_test']:.3f}"), ("tail_seconds", f"{r['tail']:.3f}"),
            ("floor_seconds", f"{r['floor']:.3f}"), ("longest_test", r["longest_test"]),
            ("longest_test_seconds", f"{r['longest']:.3f}")]
    if r["limit"]:
        out += [("limit", r["limit"][0]), ("limit_text", r["limit"][1])]
    return [("apksim.run." + k, str(v)) for k, v in out]
