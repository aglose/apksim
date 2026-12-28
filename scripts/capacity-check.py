#!/usr/bin/env python3
"""Checks scripts/capacity.py: the machine it reads (made-up /proc and /sys trees and sysctl values), what auto chooses
for it, what instrument.py makes of its options then, and the Gate between threads and between processes (order, weights,
a killed or suspended owner). No apksim, APK or JVM.
Nothing here may depend on how fast a process gets its turn on a core: CI machines are busy.

Usage: capacity-check.py"""
import argparse, fcntl, os, signal, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import capacity
import ctl
import instrument

GB = 1 << 30
FAILED = []


def check(name, got, want):
    if got != want:
        FAILED.append(name)
    print(f"{'ok  ' if got == want else 'FAIL'} {name}" + ("" if got == want else f": {got!r}, expected {want!r}"))


def linux(files, count=64, affinity=None, total=256, free=200):
    """A machine() over a made-up tree: {path: text}, beside a /proc/meminfo of [total] and [free] GB."""
    with tempfile.TemporaryDirectory() as root:
        files = {"proc/meminfo": f"MemTotal:  {total * GB // 1024} kB\nMemFree: 1 kB\nMemAvailable:  {free * GB // 1024} kB\n", **files}
        for path, text in files.items():
            os.makedirs(os.path.dirname(os.path.join(root, path)), exist_ok=True)
            with open(os.path.join(root, path), "w") as f:
                f.write(text + "\n")
        return capacity.machine(root, affinity=affinity, count=count)


def machines():
    m = linux({})
    check("no cgroup: the host", (m.cores, m.memory, m.available, m.limits), (64, 256 * GB, 200 * GB, ""))
    check("affinity", linux({}, affinity=6)[:1] + linux({}, affinity=6)[5:], (6, "an affinity of 6 of the host's 64 cores"))
    cg = "sys/fs/cgroup/"
    # A container's usual view: its group is the root it sees (a cgroup namespace).
    m = linux({"proc/self/cgroup": "0::/", cg + "cpu.max": "250000 100000", cg + "memory.max": str(8 * GB),
               cg + "memory.current": str(3 * GB), cg + "memory.stat": f"anon 5\ninactive_file {GB}\n"})
    check("v2: cpu.max, memory.max", (m.cores, m.memory, m.available), (2.5, 8 * GB, 6 * GB))
    check("v2: the limits named", m.limits, "a CPU quota of 2.5 of the host's 64 cores, a memory limit of the host's 256 GB")
    check("v2: described", capacity.describe(m), f"2.5 cores, 8 GB ({m.limits})")
    # A service of a limited slice: the tightest limit on the way up counts, "max" is none.
    m = linux({"proc/self/cgroup": "0::/ci.slice/job.service", cg + "ci.slice/cpu.max": "400000 100000",
               cg + "ci.slice/job.service/cpu.max": "max 100000", cg + "ci.slice/job.service/memory.max": "max",
               cg + "ci.slice/job.service/memory.high": str(4 * GB), cg + "ci.slice/memory.max": str(16 * GB)})
    check("v2: the parents' limits, memory.high", (m.cores, m.memory), (4, 4 * GB))
    # The host's path in /proc/self/cgroup, not in the container's mount.
    m = linux({"proc/self/cgroup": "0::/system.slice/docker-abc.scope", cg + "cpu.max": "300000 100000"})
    check("v2: a path outside the mount", m.cores, 3)
    m = linux({"proc/self/cgroup": "0::/../../x", cg + "cpu.max": "300000 100000"})
    check("v2: a path above the namespace", m.cores, 3)
    m = linux({"proc/self/cgroup": "5:cpu,cpuacct:/docker/abc\n4:memory:/docker/abc\n1:name=systemd:/x",
               cg + "cpu,cpuacct/docker/abc/cpu.cfs_quota_us": "-1", cg + "cpu,cpuacct/docker/cpu.cfs_quota_us": "150000",
               cg + "cpu,cpuacct/docker/cpu.cfs_period_us": "100000",
               cg + "memory/docker/abc/memory.limit_in_bytes": str(2 * GB), cg + "memory/docker/abc/memory.usage_in_bytes": str(GB),
               cg + "memory/memory.limit_in_bytes": "9223372036854771712"})
    check("v1: quota of a parent, memory limit", (m.cores, m.memory, m.available), (1.5, 2 * GB, GB))
    check("a quota over the host's cores", linux({"proc/self/cgroup": "0::/", cg + "cpu.max": "800000 100000"}, count=4).cores, 4)

    mac = {"hw.ncpu": 12, "hw.memsize": 24 * GB, "hw.perflevel0.logicalcpu": 8, "hw.perflevel1.logicalcpu": 4,
           "kern.memorystatus_level": 50}
    m = capacity.machine(sysctl=mac)
    check("Mac", m, (12, 8, 4, 24 * GB, 12 * GB, ""))
    check("Mac: described", capacity.describe(m), "12 cores (4 of them efficiency cores), 24 GB")
    vm = capacity.machine(sysctl={"hw.ncpu": 3, "hw.memsize": 7 * GB, "hw.perflevel0.logicalcpu": 3})
    check("Mac VM: one kind of core", vm[:5], (3, 3, 0, 7 * GB, None))
    sp = capacity.machine(sysctl={"hw.ncpu": 18, "hw.memsize": 64 * GB, "hw.perflevel0.logicalcpu": 6, "hw.perflevel1.logicalcpu": 12,
                                  "hw.perflevel1.name": "Performance"})
    check("Mac: super and performance cores are all fast", sp[:3], (18, 18, 0))
    check("a gate of no slots gives none", capacity.Gate(0).try_take(), None)
    check("sizes unknown", capacity.machine("/nonexistent", affinity=2, count=8)[:5], (2, 2, 0, None, None))


def choices():
    def m(cores, gb, free=None, slow=0):
        return capacity.Machine(cores, cores - slow, slow, gb * GB if gb else None, free * GB if free else None, "")
    by_cores = [capacity.shards(m(c, 256))[0] for c in (1, 2, 2.5, 4, 8, 16, 64)]
    check("shards grow with the cores", by_cores, sorted(by_cores))
    check("one core, two shards: a test process waits as much as it computes", by_cores[0], 2)
    check("memory holds the shards back", capacity.shards(m(64, 5))[0], int((5 * GB - capacity.SPARE_MEMORY) / capacity.SHARD_MEMORY))
    check("so does memory in use", capacity.shards(m(64, 64, 4))[0], int((4 * GB - capacity.SPARE_MEMORY) / capacity.SHARD_MEMORY))
    check("one or two processes are larger", [capacity.shards(m(64, None)._replace(memory=b))[0] for b in (2.19e9, 2.21e9, 3.39e9, 3.41e9, 4.19e9, 4.21e9)],
          [1, 1, 1, 3, 3, 4])
    check("and leave less for those booted ahead", [capacity.ahead(m(64, None)._replace(memory=4e9), n) for n in (1, 2, 3)], [6, 2, 2])
    check("and the reason says so", "memory free for tests" in capacity.shards(m(64, 64, 3))[1], True)
    check("no memory at all: still one", capacity.shards(m(8, 8, 0.1))[0], 1)
    check("a short suite gets fewer", [capacity.shards(m(64, 256), s)[0] for s in (0, 5, 25)], [1, 1, 3])
    check("several suites fill more", capacity.budget(m(8, 256))[0] >= capacity.shards(m(8, 256))[0], True)
    check("a budget does not depend on what is free now", {capacity.budget(m(10, 24, free))[0] for free in (2, 4, 15, None)}, {12})
    check("but on the memory there is", capacity.budget(m(64, 5))[0], int((5 * GB - capacity.SPARE_MEMORY) / capacity.SHARD_MEMORY))
    n, pool, _ = capacity.jobs(m(8, 256))
    check("the pool is twice -j", pool, 2 * n)
    for cores, gb in ((4, 3), (4, 6), (12, 6), (64, 16), (2, 1)):
        n, pool, why = capacity.jobs(m(cores, gb))
        fits = n * capacity.JOB_MEMORY + pool * capacity.POOLED_MEMORY + capacity.SPARE_MEMORY <= gb * GB or (n, pool) == (1, 0)
        check(f"-j {n} and {pool} ahead fit in {gb} GB", (fits, "memory" in why or pool == 2 * n), (True, True))


def threads(gate, name):
    """Eight threads, on one free slot and then on two: each in its turn, and never more than there are slots."""
    now, most, order, lock, both = [0], [0], [], threading.Lock(), threading.Event()

    def one(i):
        with gate.take():
            with lock:
                order.append(i)
                now[0] += 1
                most[0] = max(most[0], now[0])
            time.sleep(0.03)
            if both.is_set():  # (on two slots: until a second one is here too, however late it wakes)
                wait_for(lambda: most[0] > 1)
            with lock:
                now[0] -= 1
    ts = []
    first = [gate.take(), gate.take()]
    for i in range(8):
        ts.append(threading.Thread(target=one, args=(i,)))
        ts[-1].start()
        while gate.usage()[2] < 1 or len(gate._line) < i + 1:
            time.sleep(0.001)
    check(f"{name}: no passing a waiter", gate.try_take(), None)
    first[0].release()
    first[0].release()  # (a second release gives nothing back)
    wait_for(lambda: len(order) >= 4)
    alone = most[0]
    both.set()
    first[1].release()
    for t in ts:
        t.join()
    check(f"{name}: one at a time, then two", (alone, most[0]), (1, 2))
    check(f"{name}: in order", order[:4] + sorted(order[4:]), list(range(8)))
    # Waiters that stop wanting a slot: they leave the line, the first and one behind it, and the one who still waits goes on.
    held, wanted, got = [gate.take(), gate.take()], threading.Event(), {}
    ts = [threading.Thread(target=lambda i=i, w=w: got.__setitem__(i, gate.take(wanted=w))) for i, w in
          enumerate((lambda: not wanted.is_set(), lambda: not wanted.is_set(), None))]
    for i, t in enumerate(ts):
        t.start()
        wait_for(lambda: len(gate._line) == i + 1)
    wanted.set()
    for t in ts[:2]:
        t.join(20)
    check(f"{name}: no slot for who wants none any more", (got, gate.usage()[0], len(gate._line)), ({0: None, 1: None}, 2, 1))
    held[0].release()
    ts[2].join(20)
    check(f"{name}: the one behind them gets it", bool(got.get(2)), True)
    for s in (held[1], got[2]):
        s.release()
    check(f"{name}: all given back", gate.usage(), (0, 0, 0))


def weights(gate, name):
    """On 4 slots and 10 of memory."""
    a, b = gate.take(slots=2.5, memory=4), gate.take(slots=1, memory=4)
    check(f"{name}: usage", gate.usage()[:2], (3.5, 8))
    check(f"{name}: no core left", gate.try_take(slots=1), None)
    check(f"{name}: no memory left", gate.try_take(slots=0.5, memory=3), None)
    c = gate.try_take(slots=0.5, memory=2)
    check(f"{name}: what fits", bool(c), True)
    for s in (a, b, c):
        s.release()
    check(f"{name}: spare", (gate.try_take(slots=4, spare=1), bool(gate.try_take(slots=3, spare=1))), (None, True))
    gate = type(gate)(gate.slots, gate.memory, gate.folder and gate.folder + "-big")
    big = gate.take(slots=99, memory=99)  # more than there is: alone, rather than never
    check(f"{name}: more than there is", (bool(big), gate.try_take(slots=0.1)), (True, None))
    big.release()


CHILD = """
import sys, time
sys.path.insert(0, sys.argv[1])
import capacity
gate = capacity.Gate(int(sys.argv[3]), folder=sys.argv[2])
for _ in range(int(sys.argv[5])):
    slot = gate.take()
    print(sys.argv[4], "took", flush=True)
    time.sleep(float(sys.argv[6]))
    print(sys.argv[4], "gives", flush=True)
    slot.release()
"""


def child(folder, slots, name, rounds, hold, out):
    return subprocess.Popen([sys.executable, "-c", CHILD, HERE, folder, str(slots), name, str(rounds), str(hold)], stdout=out)


def wait_for(what, seconds=20):
    end = time.time() + seconds
    while not what() and time.time() < end:
        time.sleep(0.01)
    return what()


def suspend(p, folder):
    """SIGSTOP to [p], a waiter, but not in the middle of a look: stopped with the folder's lock held it blocks every run."""
    while True:
        p.send_signal(signal.SIGSTOP)
        os.waitpid(p.pid, os.WUNTRACED)
        with open(os.path.join(folder, "lock"), "a") as f:
            try:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return
            except BlockingIOError:
                p.send_signal(signal.SIGCONT)


def processes(d):
    """Several processes on one folder."""
    folder, log = os.path.join(d, "jobs"), os.path.join(d, "log")
    gate = capacity.Gate(2, folder=folder)
    with open(log, "a") as out:
        mine = [gate.take(), gate.take()]
        kids = []
        for i in range(5):  # in line one after another, so that their order is known
            kids.append(child(folder, 2, f"r{i}", 4, 0.05, out))
            wait_for(lambda: gate.usage()[2] == i + 1)
        check("processes: five in line", gate.usage()[2], 5)
        mine[0].release()
        wait_for(lambda: open(log).read().count("took") >= 5)
        mine[1].release()
        for k in kids:
            k.wait()
    lines = [x.split() for x in open(log).read().splitlines()]
    now = most = 0
    for _, what in lines:
        now += 1 if what == "took" else -1
        most = max(most, now)
    took = [who for who, what in lines if what == "took"]
    # (At most two: the second in line looks every 100 ms, so it can miss the 50 ms that another holds its slot.)
    check("processes: never over two at once", (most <= 2, len(took)), (True, 20))
    # One slot until the fifth has had it, and r0 asks again as soon as it gives it back: nobody passes those in line.
    check("processes: the first five in order", took[:5], [f"r{i}" for i in range(5)])
    with open(os.devnull, "w") as out:
        kids = [child(folder, 2, f"two{i}", 1, 60, out) for i in range(3)]
        check("processes: two at once, one waits", wait_for(lambda: gate.usage() == (2, 0, 1)), True)
        for k in kids:
            k.kill()
            k.wait()

    # A holder that is killed gives its slot back at once; so does one that dies waiting, with its place in line.
    with open(os.devnull, "w") as out:
        holder = child(folder, 1, "holder", 1, 60, out)
        one = capacity.Gate(1, folder=folder)
        wait_for(lambda: one.usage()[0] == 1)
        waiter = child(folder, 1, "waiter", 1, 60, out)
        check("killed: one holds, one waits", (wait_for(lambda: one.usage()[2] == 1), one.usage()[0]), (True, 1))
        waiter.send_signal(signal.SIGKILL)
        waiter.wait()
        check("killed: a dead waiter leaves the line", one.usage(), (1, 0, 0))
        start = time.time()
        threading.Timer(0.3, holder.send_signal, (signal.SIGKILL,)).start()
        with one.take() as slot:
            check("killed: its slot is free", 0.25 < time.time() - start < 20 and slot.waited < 20, True)  # (of its 60 s)
        holder.wait()

    # A run suspended while first in line is passed, and has its turn when it goes on.
    with open(log, "w") as out:
        with one.take():
            asleep = child(folder, 1, "asleep", 1, 0, out)
            wait_for(lambda: one.usage()[2] == 1)
            suspend(asleep, folder)
        with one.take() as slot:
            check("suspended: passed, but not at once", 1 < slot.waited < capacity.ASLEEP + 15, True)
            check("suspended: still in line", one.usage(), (1, 0, 1))
            asleep.send_signal(signal.SIGCONT)
        check("suspended: its turn when it goes on", (asleep.wait(20), open(log).read().count("took")), (0, 1))

    # What a waiter costs: the first in line looks every 50 ms.
    with one.take():
        t = threading.Thread(target=lambda: one.take().release())
        t.start()
        wait_for(lambda: one.usage()[2] == 1)
        cpu = time.process_time()
        time.sleep(2)
        cpu = time.process_time() - cpu
    t.join()
    print(f"     a waiter's CPU: {cpu / 2 * 100:.1f}% of a core")
    check("a waiter does not spin", cpu < 0.2, True)
    check("the folder's files stay few", len(os.listdir(folder)) < 10, True)


def settings(d):
    for k in ("APKSIM_HOME", "APKSIM_JOBS", "APKSIM_JOBS_DIR"):
        os.environ.pop(k, None)
    check("no APKSIM_JOBS, no gate", capacity.shared_gate(d), None)
    for bad in ("0", "-1", "two", "1.5"):
        try:
            got = capacity.shared_gate(d, bad)
        except ValueError:
            got = "refused"
        check(f"APKSIM_JOBS={bad}", got, "refused")
    g = capacity.shared_gate(d, "3")
    check("a checkout's folder", (g.slots, g.folder), (3, os.path.join(d, "work", "jobs")))
    release = os.path.join(d, "installed")
    os.makedirs(os.path.join(release, "work"))
    open(os.path.join(release, "work", "release"), "w").close()
    # (The launcher's rule, which ctl.py has too: scripts/check-state-folders.sh holds those two together.)
    check("a release's folder", capacity.state_folder(release), ctl.installed_state())
    small = capacity.Machine(4, 4, 0, 5 * GB, GB, "")
    check("its pool: twice, or what memory holds", (capacity.pool_gate(g, None).slots, capacity.pool_gate(g, small).slots),
          (6, int((5 * GB - capacity.SPARE_MEMORY - 3 * capacity.SHARD_MEMORY) / capacity.POOLED_MEMORY)))
    os.environ["APKSIM_JOBS_DIR"] = os.path.join(d, "volume")
    check("APKSIM_JOBS_DIR", capacity.shared_gate(d, "auto").folder, os.path.join(d, "volume"))


def sized(d):
    """What instrument.py makes of its options on a Machine (size_run): -j, the pool, and the shards or the workers."""
    def run(m, jobs=None, apksim=None, isolate=True, **given):
        a = argparse.Namespace(**dict(dict(j=None, shards=1, shard=None, workers=None, replay_worker=None, prewarm=None, timings=[], apksim=apksim, isolate=isolate), **given))
        os.environ.pop("APKSIM_JOBS", None)
        if jobs:
            os.environ.update(APKSIM_JOBS=jobs, APKSIM_JOBS_DIR=os.path.join(d, "sized"))
        instrument.GATES[:] = []
        here, capacity.machine = capacity.machine, lambda: m
        try:
            instrument.size_run(a, refuse)
        except Refused as e:
            return str(e)
        finally:
            capacity.machine = here
            os.environ.pop("APKSIM_JOBS", None)
        return a.j, a.prewarm, a.workers or a.shards

    class Refused(Exception):
        pass

    def refuse(text):
        raise Refused(text)
    big, mid = capacity.Machine(64, 64, 0, 256 * GB, None, ""), capacity.Machine(12, 8, 4, 24 * GB, 16 * GB, "")
    before = max(1, min(4, (os.cpu_count() or 2) // 3))
    check("-j without a word: as before there was an auto", (run(big), run(mid)), ((before, "on", 1),) * 2)
    check("-j auto: the whole machine", run(big, j="auto"), (42, "84", 1))
    check("-j auto, 12 cores", run(mid, j="auto"), (6, "12", 1))
    check("numbers given win", run(mid, j=3, prewarm="2", shards=5), (3, "2", 5))
    check("--shards auto", run(mid, isolate=False, shards="auto")[2], 11)
    check("--workers auto: as --shards auto", run(mid, isolate=False, workers="auto")[2], 11)
    xml = os.path.join(d, "timings.xml")
    with open(xml, "w") as f:
        f.write('<testsuite><testcase classname="C" name="m" time="55"/></testsuite>')
    check("--workers auto of a short suite, and of a machine's share of it",
          [run(mid, isolate=False, workers="auto", timings=[xml], **x)[2] for x in ({}, dict(shards=3, shard=0))], [6, 2])
    check("--workers auto on 12 cores and 8 GB: as many booted ahead as memory holds beside them, unless said",
          [run(capacity.Machine(12, 12, 0, 8 * GB, int(7.5 * GB), ""), isolate=False, workers="auto", **x)[1:] for x in
           ({}, dict(prewarm="on"))], [("2", 8), ("on", 8)])
    check("auto for both, or with --isolate or --shard", ["auto" in run(mid, **x) for x in (
        dict(isolate=False, workers="auto", shards="auto"), dict(isolate=False, workers=2, shards="auto"), dict(workers="auto"),
        dict(isolate=False, shards="auto", shard=0))], [True] * 4)
    check("APKSIM_JOBS=auto: -j as without it", run(mid, "auto"), (before, "on", 1))
    check("APKSIM_JOBS=3: -j is 3", run(mid, "3"), (3, "on", 1))
    check("APKSIM_JOBS=3: auto is 3 at most", [run(mid, "3", j="auto")[0]] + [
        run(mid, "3", isolate=False, **{o: "auto"})[2] for o in ("shards", "workers")], [3] * 3)

    # A container launcher: the engine's machine, which `docker info` tells.
    docker = os.path.join(d, "docker")

    def engine(script):
        with open(docker, "w") as f:
            f.write("#!/bin/sh\n" + script)
        os.chmod(docker, 0o755)
    engine(f'[ "$*" = "--context ci info --format {{{{.NCPU}}}} {{{{.MemTotal}}}}" ] && echo 4 {8 * GB}')
    launcher = f"{docker} --context ci run --rm --cpus 1 apksim:ci"
    check("docker: the engine's 4 cores", run(mid, apksim=launcher, j="auto"), (2, "4", 1))
    check("docker exec", run(mid, apksim=f"{docker} --context ci exec sim apksim", j="auto"), (2, "4", 1))
    check("docker: --shards auto", run(mid, apksim=launcher, isolate=False, shards="auto")[2], 5)
    check("docker: --workers auto", run(mid, apksim=launcher, isolate=False, workers="auto")[2], 5)
    run(mid, "auto", launcher)
    check("docker: APKSIM_JOBS=auto", instrument.GATES[0].slots, 6)
    engine("echo 0 0; exit 1\n")  # (what docker prints without its daemon)
    check("docker does not answer: without auto nothing asks it", run(mid, apksim=launcher), (before, "on", 1))
    check("docker does not answer: a number works", run(mid, "3", launcher), (3, "on", 1))
    check("docker does not answer: auto is refused", ["give a number" in run(mid, *x[0], **x[1]) for x in (
        ((None, launcher), dict(j="auto")), ((None, launcher, False), dict(shards="auto")), ((None, launcher, False), dict(workers="auto")), (("auto", launcher), {}))], [True] * 4)
    instrument.GATES[:] = []


def main():
    machines()
    choices()
    with tempfile.TemporaryDirectory() as d:
        threads(capacity.Gate(2), "threads")
        threads(capacity.Gate(2, folder=os.path.join(d, "t")), "threads on files")
        weights(capacity.Gate(4, memory=10), "weights")
        weights(capacity.Gate(4, memory=10, folder=os.path.join(d, "w")), "weights on files")
        processes(d)
        settings(d)
        sized(d)
    sys.exit(f"{len(FAILED)} failed: {', '.join(FAILED)}" if FAILED else 0)


if __name__ == "__main__":
    main()
# Throwaway line: a draft pull request that checks the self-hosted Linux runner. Not to be merged.
