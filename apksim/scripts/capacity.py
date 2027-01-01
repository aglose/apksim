#!/usr/bin/env python3
"""What this machine can run at once, and a budget of process slots that several runs share (docs/parallel.md "Sized to
the machine", "One budget for several runs").

Three parts, used by instrument.py:

- machine(): the cores and the memory this process may use. A container's cgroup limits count (os.cpu_count() gives the
  host's cores inside a container limited to 4), and so do the process's CPU affinity and a Mac's efficiency cores.
- shards(), jobs() and budget(): how many test processes that is (--shards auto and --workers auto, -j auto and the pool
  beside it, APKSIM_JOBS=auto), from what a test process was measured to take. Each returns the reason too, to print.
- Gate: take() a slot before a process starts, release() it when the process has ended. First come, first served, for
  the threads of one process, or, given a folder, for every process on the machine that uses that folder (APKSIM_JOBS).

As a command: `capacity.py` prints the machine, what auto chooses on it and the slots in use; `capacity.py --json` the
same for scripts.
"""
import collections, contextlib, json, math, os, re, subprocess, sys, threading, time
if os.name != "nt":
    import fcntl

# What a test process takes, measured on the test app's suite (docs/parallel.md "Sized to the machine").
EFFICIENCY_CORE = 0.5  # an efficiency core counts as half a core
SHARD_CORES = 1.0      # cores per process of --shards or --workers, and SHARD_EXTRA more: a test process waits as much as
SHARD_EXTRA = 1        # it computes, so one more than the cores was fastest on 3- and 4-core runners (docs/parallel.md)
JOB_CORES = 1.5        # cores per -j of --isolate, the boots ahead of it included
SLOT_CORES = 1.0       # cores per process of APKSIM_JOBS=auto, whatever it runs, and SLOT_EXTRA more
SLOT_EXTRA = 2
SHARD_MEMORY = 800e6   # bytes of a process that runs a share of a suite, with two or more others
HALF_MEMORY = 1200e6   # bytes of one that runs half of it or all: one or two processes grow larger (1.12 GB measured)
JOB_MEMORY = 500e6     # bytes of a process that runs one test or a group
POOLED_MEMORY = 300e6  # bytes of a process booted ahead (--prewarm), waiting for its test
SPARE_MEMORY = 1000e6  # bytes left to the rest of the machine
SHARD_WORK = 10.0      # seconds of tests under which one more shard does not pay for its start
ASLEEP = 5.0           # seconds without a look after which a waiting run counts as suspended, and others may pass it

Machine = collections.namedtuple("Machine", "cores performance efficiency memory available limits")
Machine.__doc__ = """cores: usable ones, a fraction under a cgroup quota; performance, efficiency: how they split on a
Mac (efficiency 0 elsewhere); memory: bytes usable in all; available: bytes free for new processes now (None: unknown);
limits: what keeps it under the hardware, as text ("cpu.max of 4 of the host's 64 cores")."""


def _read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except (OSError, UnicodeDecodeError):
        return None


def _number(text):
    """A cgroup file's number; None for a missing file, "max", v1's -1, and v1's "no limit" (close to 2^63)."""
    try:
        n = int((text or "").split()[0])
    except (ValueError, IndexError):
        return None
    return n if 0 < n < 1 << 60 else None


def _cgroup_folders(root):
    """{controller: [folders]} of this process, each from its own group up to the root of the hierarchy it can see;
    "" is cgroup v2. A container often sees its own group mounted as the root while /proc/self/cgroup names the host's
    path: the folders that path names are then missing here, and the walk up ends at the mount, the right one."""
    out = {}
    base = os.path.join(root, "sys/fs/cgroup")
    for line in (_read(os.path.join(root, "proc/self/cgroup")) or "").splitlines():
        parts = line.split(":", 2)
        if len(parts) != 3:
            continue
        names = parts[1].split(",")
        if parts[1] == "":
            mounts = [("", m) for m in (base, os.path.join(base, "unified"))]
        else:
            mounts = [(n, os.path.join(base, m)) for n in names if n in ("cpu", "memory") for m in (parts[1], n)]
        at = [p for p in os.path.normpath("/" + parts[2]).split("/") if p]
        for name, mount in mounts:
            if os.path.isdir(mount):
                out.setdefault(name, []).extend(os.path.join(mount, *at[:i]) for i in range(len(at), -1, -1))
    return {k: list(dict.fromkeys(d for d in v if os.path.isdir(d))) for k, v in out.items()}


def _cgroup(root):
    """(cores, memory limit, memory still free under it), each None without a limit: the tightest of the folders'."""
    folders = _cgroup_folders(root)
    cores, memory, free = [], [], []
    for d in folders.get("", []):
        quota = (_read(os.path.join(d, "cpu.max")) or "").split()
        if len(quota) == 2 and quota[0].isdigit() and quota[1].isdigit() and int(quota[1]):
            cores.append(int(quota[0]) / int(quota[1]))
        # (memory.high does not kill, but past it every allocation is throttled: a limit for this purpose)
        limits = [n for n in (_number(_read(os.path.join(d, f))) for f in ("memory.max", "memory.high")) if n]
        if limits:
            memory.append(min(limits))
            free.append(min(limits) - _used(d, "memory.current", "inactive_file"))
    for d in folders.get("cpu", []):
        quota, period = (_number(_read(os.path.join(d, f"cpu.cfs_{f}_us"))) for f in ("quota", "period"))
        if quota and period:
            cores.append(quota / period)
    for d in folders.get("memory", []):
        limit = _number(_read(os.path.join(d, "memory.limit_in_bytes")))
        if limit:
            memory.append(limit)
            free.append(limit - _used(d, "memory.usage_in_bytes", "total_inactive_file"))
    return min(cores, default=None), min(memory, default=None), min(free, default=None)


def _used(folder, usage, cache):
    """Bytes in use in a cgroup, without file pages the kernel drops when something needs the room."""
    used = _number(_read(os.path.join(folder, usage))) or 0
    stat = re.search(rf"^{cache} (\d+)$", _read(os.path.join(folder, "memory.stat")) or "", re.M)
    return max(0, used - (int(stat[1]) if stat else 0))


def _sysctl():
    """The Mac's sizes: {name: number}. A name this Mac lacks (a VM's efficiency cores) is left out."""
    names = ["hw.ncpu", "hw.memsize", "hw.perflevel0.logicalcpu", "hw.perflevel1.logicalcpu", "kern.memorystatus_level"]
    try:
        out = subprocess.run(["/usr/sbin/sysctl"] + names, capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return {}
    sizes = {k: int(v) for k, v in re.findall(r"^([\w.]+): (\d+)$", out, re.M)}
    kind = re.search(r"^hw\.perflevel1\.name: (.+)$", subprocess.run(["/usr/sbin/sysctl", "hw.perflevel1.name"], capture_output=True,
                                                                     text=True, timeout=10).stdout if sizes else "", re.M)
    if kind:
        sizes["hw.perflevel1.name"] = kind.group(1).strip()
    return sizes


def machine(root="/", sysctl=None, affinity=None, count=None):
    """The Machine this process runs on. A check passes its own: [root] (a folder holding proc/ and sys/), [sysctl] (a
    dict as _sysctl's, on a Mac), [affinity] (how many CPUs the process may use) and [count] (the host's)."""
    count = count or os.cpu_count() or 1
    if root == "/" and os.name == "nt" and sysctl is None:
        # MEMORYSTATUSEX: two DWORDs followed by seven DWORDLONGs, total and available physical bytes first.
        import ctypes
        status = (ctypes.c_ulonglong * 8)()
        status[0] = ctypes.sizeof(status)
        total, free = status[1:3] if ctypes.windll.kernel32.GlobalMemoryStatusEx(status) else (None, None)
        return Machine(count, count, 0, total, free, "")
    if sysctl is None and root == "/" and sys.platform == "darwin":
        sysctl = _sysctl()
    if sysctl is not None:
        n, fast, slow = (sysctl.get(k, 0) for k in ("hw.ncpu", "hw.perflevel0.logicalcpu", "hw.perflevel1.logicalcpu"))
        n = n or count
        # (one kind of core, as in a VM; or a second level that is not efficiency cores, as a chip with super and
        # performance cores names its levels)
        if not slow or fast + slow != n or sysctl.get("hw.perflevel1.name", "Efficiency") != "Efficiency":
            fast, slow = n, 0
        memory = sysctl.get("hw.memsize")
        # The share of memory macOS counts as free for processes (`memory_pressure` prints it): free and file pages, and
        # what it can still compress.
        level = sysctl.get("kern.memorystatus_level")
        return Machine(n, fast, slow, memory, memory * level // 100 if memory and level is not None else None, "")
    if affinity is None and root == "/" and hasattr(os, "sched_getaffinity"):
        affinity = len(os.sched_getaffinity(0))
    info = dict(re.findall(r"^(\w+):\s+(\d+) kB$", _read(os.path.join(root, "proc/meminfo")) or "", re.M))
    total, free = (int(info[k]) * 1024 if k in info else None for k in ("MemTotal", "MemAvailable"))
    quota, limit, under = _cgroup(root)
    cores, said = count, []
    if affinity and affinity < cores:
        cores = affinity
        said.append(f"an affinity of {affinity}")
    if quota and quota < cores:
        cores = quota
        said = [f"a CPU quota of {quota:g}"]
    said = [f"{s} of the host's {count} cores" for s in said]
    if limit and (total is None or limit < total):
        said.append("a memory limit" + (f" of the host's {_gb(total)}" if total else ""))
        total = limit
    if under is not None:
        free = under if free is None else min(free, under)
    return Machine(cores, cores, 0, total, free, ", ".join(said))


def engine_machine(client):
    """The Machine behind a container engine, asked with [client] (the words before `run`: ["docker", "--context", "ci"]):
    on a Mac a VM, which has fewer cores and less memory than the Mac. None when it does not answer. What is free there is
    not known. A --cpus or --memory of `docker run` is no limit here: every test process is a container of its own, so it
    bounds each of them, not all together."""
    podman = any(os.path.basename(w) == "podman" for w in client)
    fields = "{{.Host.CPUs}} {{.Host.MemTotal}}" if podman else "{{.NCPU}} {{.MemTotal}}"
    try:
        r = subprocess.run(client + ["info", "--format", fields], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None
    sizes = re.fullmatch(r"(\d+) (\d+)", r.stdout.strip())
    # (without its daemon, docker prints "0 0" and fails)
    if r.returncode or not sizes or not int(sizes[1]) or not int(sizes[2]):
        return None
    n = int(sizes[1])
    return Machine(n, n, 0, int(sizes[2]), None, "the container engine's")


def _gb(n):
    return f"{n / (1 << 30):.0f} GB" if n >= 10 << 30 else f"{n / (1 << 30):.1f} GB".replace(".0 ", " ")


def describe(m):
    """"12 cores (4 of them efficiency cores), 24 GB"."""
    return (f"{m.cores:g} core{'' if m.cores == 1 else 's'}" + (f" ({m.efficiency} of them efficiency cores)" if m.efficiency else "")
            + (f", {_gb(m.memory)}" if m.memory else "") + (f" ({m.limits})" if m.limits else ""))


def _room(m):
    """Bytes of memory test processes may take now, or None when the machine does not say."""
    known = [n for n in (m.memory, m.available) if n is not None]
    return max(0, min(known) - SPARE_MEMORY) if known else None


def _memory(n):
    """Bytes that [n] processes take that share a suite."""
    return max(n * SHARD_MEMORY, min(n, 2) * HALF_MEMORY)


def _by_cores(m, each, extra=0):
    return max(1, int((m.performance + EFFICIENCY_CORE * m.efficiency) / each + 1e-6)) + extra


def _fit(m, cores, extra=0):
    """(N, reason): processes of [cores] each, and [extra] more, that run a share of a suite, in the cores and the memory
    of [m]."""
    n, why, room = _by_cores(m, cores, extra), describe(m), _room(m)
    if room is not None and _memory(n) > room:
        n, why = next((k for k in range(n - 1, 1, -1) if _memory(k) <= room), 1), f"{why}, {_gb(room)} of memory free for tests"
    return n, why


def shards(m, seconds=None):
    """(N, reason) for --shards auto and --workers auto on Machine [m]. [seconds]: the suite's measured test time, when known: a short suite
    gets fewer, since each process has its start to earn back."""
    n, why = _fit(m, SHARD_CORES, SHARD_EXTRA)
    if seconds is not None and max(1, math.ceil(seconds / SHARD_WORK)) < n:
        n, why = max(1, math.ceil(seconds / SHARD_WORK)), f"{why}, {seconds:.0f} s of tests"
    return n, why


def ahead(m, n):
    """How many processes booted ahead of their work the memory of Machine [m] holds beside [n] workers, or None when the
    machine does not say."""
    room = _room(m)
    return None if room is None else max(0, int((room - _memory(n)) / POOLED_MEMORY))


def jobs(m):
    """(N, pool, reason) for -j auto (--isolate) on Machine [m]: N tests at a time, and [pool] processes booted ahead:
    twice N (docs/test-pool.md), or as many as the memory left by N test processes holds."""
    n, why = _by_cores(m, JOB_CORES), describe(m)
    pool, room = 2 * n, _room(m)
    if room is not None:
        fit = max(1, int(room / JOB_MEMORY))
        if fit < n:
            n, why = fit, f"{why}, {_gb(room)} of memory free for tests"
        pool = min(2 * n, max(0, int((room - n * JOB_MEMORY) / POOLED_MEMORY)))
        if pool < 2 * n and fit >= n and "free for tests" not in why:
            why += f", {_gb(room)} of memory free for tests"
    return n, pool, why


def budget(m):
    """(N, reason) for APKSIM_JOBS=auto on Machine [m]: the processes of all runs together. More than shards() gives one
    suite: its last shards wait for the longest one, while other suites fill the cores. From the memory there is in all,
    not what is free now: runs that start one after another must all get the same N, and the first ones use memory."""
    return _fit(m._replace(available=None), SLOT_CORES, SLOT_EXTRA)


class Slot:
    """What Gate.take() gave: release() it (once or more: the first counts), or use it in a `with`. .waited: the
    seconds take() waited for it."""

    def __init__(self, gate, slots, memory, waited, claim):
        self.slots, self.memory, self.waited = slots, memory, waited
        self._gate, self._claim, self._once = gate, claim, threading.Lock()

    def release(self):
        with self._once:
            gate, self._gate = self._gate, None
        if gate:
            gate._release(self)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.release()


class Gate:
    """[slots] (and [memory], in whatever unit its callers use) that whoever starts processes takes from first:

        gate = Gate(4)                      # the threads of this process
        gate = Gate(4, folder=DIR)          # and every process on the machine whose Gate has the same folder
        with gate.take():                   # waits its turn: first come, first served
            run a process
        slot = gate.try_take(spare=1)       # or None: never waits, never passes a waiter, leaves [spare] slots free

    take(slots=S, memory=M) weighs a start, fractions allowed: S can be cores as well as processes. One that asks for
    more than there is gets its turn when nothing else holds a slot, rather than never. Do not take() while holding a
    slot: two threads doing so can wait for each other.

    With a folder, each slot held and each process waiting is a small file there, locked (flock) by its owner for as
    long as it is true. The kernel drops the lock when the owner ends, however it ends, so a killed run's slots are free
    at once, and no process ID is read: containers sharing the folder as a volume work. A process has one place in the
    folder's line at a time (its threads line up in the process), so runs take turns whatever number of threads each has.
    A waiting run that is suspended (Ctrl-Z, a paused container) is passed after ASLEEP seconds, and has its place again
    when it goes on; slots it holds stay held. (Stopped in the 0.1 ms of a look, with the folder's lock, it does block the
    others until it goes on: no one else can drop a lock.) Everyone should give the same number of slots: each Gate compares the slots
    held with its own, so one with fewer, first in line, waits (and holds up the rest) until that few are held."""

    def __init__(self, slots, memory=None, folder=None):
        self.slots, self.memory, self.folder = slots, memory, folder
        self._cond, self._line, self._held = threading.Condition(), collections.deque(), {}
        if folder:
            if os.name == "nt":
                raise ValueError("APKSIM_JOBS needs Unix file locks. Use -j, --shards or --workers on Windows.")
            os.makedirs(folder, exist_ok=True)
            with self._locked():  # (a folder that cannot be locked fails here, not at the first start)
                pass

    def take(self, slots=1, memory=0, wanted=None):
        """A Slot, waiting for it; or None as soon as [wanted]() is false, seen within half a second. That is called with
        this gate's own lock held: it may take no lock that is held around a call of this gate."""
        start, me, place = time.monotonic(), object(), [None, 0]
        with self._cond:
            self._line.append(me)
            try:
                while True:
                    if wanted and not wanted():
                        if place[0]:  # (its place in the folder's line)
                            self._drop(place[0][0])
                        return None
                    if self._line[0] is me:
                        claim = self._admit(slots, memory, place)
                        if claim:
                            return self._slot(slots, memory, time.monotonic() - start, claim)
                        # A release in this process wakes it at once; another's is seen at the next look: every 50 ms by
                        # the first in the folder's line, less often by those behind it.
                        self._cond.wait(min(0.5, 0.05 * (1 + place[1])) if self.folder else 0.5 if wanted else None)
                    else:
                        self._cond.wait(0.5 if wanted else None)
            finally:
                self._line.remove(me)
                self._cond.notify_all()

    def try_take(self, slots=1, memory=0, spare=0):
        with self._cond:
            if self._line or self.slots <= 0:  # (a gate of no slots, as pool_gate's with no memory: room for none)
                return None
            claim = self._admit(slots, memory, None, spare)
            return self._slot(slots, memory, 0.0, claim) if claim else None

    def usage(self):
        """(slots held, memory held, waiters): of everyone using the folder, or of this process without one."""
        with self._cond:
            if not self.folder:
                held = list(self._held.values())
                return sum(s for s, _ in held), sum(m for _, m in held), len(self._line)
            with self._locked():
                held, line, _, _ = self._claims()
                return sum(s for s, _ in held), sum(m for _, m in held), len(line)

    def _slot(self, slots, memory, waited, claim):
        slot = Slot(self, slots, memory, waited, claim)
        self._held[slot] = (slots, memory)
        return slot

    def _release(self, slot):
        if slot._claim is not True:
            self._drop(slot._claim)
        with self._cond:
            self._held.pop(slot, None)
            self._cond.notify_all()

    @staticmethod
    def _drop(claim):
        # (unlocked, not only closed: a process another thread is forking right now has a copy until it execs)
        fcntl.flock(claim, fcntl.LOCK_UN)
        claim.close()

    def _fits(self, held, slots, memory, spare):
        return not held and not spare or (
            sum(s for s, _ in held) + slots + spare <= self.slots + 1e-6
            and (self.memory is None or sum(m for _, m in held) + memory <= self.memory))

    def _admit(self, slots, memory, place, spare=0):
        """A claim when it is this caller's turn and there is room, else None. [place]: a take()'s [its waiting claim,
        how many wait ahead of it in the folder], kept between looks; None for a try_take(), which takes no place."""
        if not self.folder:
            return self._fits(list(self._held.values()), slots, memory, spare)
        with self._locked():
            held, line, awake, free = self._claims()
            mine = place[0] if place else None
            if mine:
                os.utime(mine[0].fileno())  # (this look: what tells the others that it is not suspended)
            ahead = sum(1 for t in awake if mine is None or t < mine[1])
            if not ahead and self._fits(held, slots, memory, spare):
                f = mine[0] if mine else self._claim(free)
                self._write(f, "held", slots, memory)
                return f
            if place:
                if not mine:
                    place[0] = mine = (self._claim(free), max(line, default=0) + 1)
                    self._write(mine[0], "waits", mine[1], 0)
                place[1] = ahead
            return None

    @contextlib.contextmanager
    def _locked(self):
        """The folder's own lock, held for the moment of a look: claims are read and written under it."""
        with open(os.path.join(self.folder, "lock"), "a") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(f, fcntl.LOCK_UN)

    def _claims(self):
        """The folder's claims: ([(slots, memory) held], [waiting tickets], [those of them that looked lately], the name
        of a file nobody owns)."""
        held, line, awake, free = [], [], [], None
        names = sorted(n for n in os.listdir(self.folder) if n.startswith("claim-"))
        for name in names:
            with open(os.path.join(self.folder, name)) as f:
                try:
                    fcntl.flock(f, fcntl.LOCK_SH | fcntl.LOCK_NB)
                    fcntl.flock(f, fcntl.LOCK_UN)
                    free = free or name  # its owner released it, or is gone
                    continue
                except BlockingIOError:
                    kind, a, b = f.read().split()
                    looked = os.fstat(f.fileno()).st_mtime
            if kind == "held":
                held.append((float(a), float(b)))
            else:
                line.append(int(a))
                if time.time() - looked < ASLEEP:
                    awake.append(int(a))
        return held, line, awake, free or f"claim-{len(names)}"

    def _claim(self, name):
        f = open(os.path.join(self.folder, name), "a+")
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return f

    @staticmethod
    def _write(f, *words):
        f.seek(0)
        f.truncate()
        f.write(" ".join(str(w) for w in words) + "\n")
        f.flush()


def state_folder(root):
    """Where the apksim launcher in [root] keeps its state (the launcher's own rule): $APKSIM_HOME; for an installed
    release ~/Library/Application Support/apksim on a Mac, $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere;
    else the checkout's work/."""
    if os.environ.get("APKSIM_HOME"):
        return os.environ["APKSIM_HOME"]
    if os.path.isfile(os.path.join(root, "work", "release")):
        if sys.platform == "darwin":
            return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "apksim")
        return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"), "apksim")
    return os.path.join(root, "work")


def shared_gate(root, value=None, size=machine):
    """The Gate APKSIM_JOBS asks for, or None when it is unset: N slots, or with `auto` as many as budget() gives. Shared
    by every run whose state folder is the same; $APKSIM_JOBS_DIR names another folder (a volume containers share, or
    one for two installs of apksim). [size]: gives the Machine the processes run on, asked only for `auto`. ValueError for
    anything else."""
    value = os.environ.get("APKSIM_JOBS", "") if value is None else value
    if not value:
        return None
    if value != "auto" and not (value.isdigit() and int(value) > 0):
        raise ValueError(f"APKSIM_JOBS={value}: a number of processes, 1 or more, or auto")
    slots = budget(size())[0] if value == "auto" else int(value)
    return Gate(slots, folder=os.environ.get("APKSIM_JOBS_DIR") or os.path.join(state_folder(root), "jobs"))


def pool_gate(gate, m):
    """For the processes booted ahead (--prewarm) of every run that shares [gate]: one that has booted uses no core, so
    it holds no slot of [gate], but it does use memory. So many may wait at once: twice the slots (docs/test-pool.md), or
    what fits beside as many test processes in the memory of Machine [m] (None: not known). As budget(), not from what is
    free now."""
    n, room = 2 * gate.slots, _room(m._replace(available=None)) if m else None
    if room is not None:
        n = min(n, max(0, int((room - _memory(gate.slots)) / POOLED_MEMORY)))
    return Gate(n, folder=os.path.join(gate.folder, "pool"))


def main(argv):
    if argv not in ([], ["--json"]):
        sys.exit("usage: capacity.py [--json]")
    m = machine()
    n, why = shards(m)
    j, pool, _ = jobs(m)
    try:
        gate = shared_gate(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    except ValueError as e:
        sys.exit(str(e))
    held, _, waiting = gate.usage() if gate else (0, 0, 0)
    if argv:
        print(json.dumps(dict(m._asdict(), shards=n, jobs=j, prewarm=pool, budget=budget(m)[0],
                              in_use=dict(slots=gate.slots, held=held, waiting=waiting) if gate else None)))
        return
    print(describe(m) + (f", {_gb(m.available)} of it free now" if m.available is not None else ""))
    print(f"--shards auto, --workers auto: {n}; -j auto (--isolate): {j}, with {pool} processes booted ahead; APKSIM_JOBS=auto: {budget(m)[0]}")
    if gate:
        print(f"APKSIM_JOBS: {held:g} of {gate.slots} slots held, {waiting} runs waiting ({gate.folder})")


if __name__ == "__main__":
    main(sys.argv[1:])
