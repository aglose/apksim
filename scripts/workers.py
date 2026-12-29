"""instrument.py --workers N: test processes that stay up and take their work from one queue (docs/workers.md).

--shards N fixes each process's tests before the run, so the run ends when the unluckiest shard does. Here N processes
(apksim's --test-worker, TestWorker.java) are each handed the next unit, a class or a slice of one, when they finish one,
until the queue is empty. What a worker shares is what a shard shares: the app's statics carry over within it.

instrument.py passes itself in as [core]: it runs as __main__, so an import of it here would be a second copy with
locks and process lists of its own. Standard library only, and shipped beside instrument.py.
"""
import collections, os, re, shutil, signal, sys, threading, time, traceback
import xml.etree.ElementTree as ET
import affected

HANDED = [0]  # how many units processes were given, for accounting.py
PLACED = {}  # (class, method) -> (worker, process, unit, position): where it first ran, all from 1, for the report
UNIT_TESTS = 10  # a unit's largest size when nothing measured says how long its tests take
UNITS_PER_WORKER = 12  # with --timings: a unit is at most this share of a worker's part of the run
UNITS_PER_MACHINE = 48  # --shards with --timings: the same for a machine's part, whatever its --workers is
ALONE_SECONDS = 3.0  # what a process of its own costs over a test in a worker, where no timing says it


class Unit:
    """Tests of one class that a worker runs in one go. [alone]: in a process of their own (--isolate-classes, a
    retry). [tries]: how often a process was given it and gave no result at all. [retry]: which rerun this is."""

    def __init__(self, tests, alone=False, tries=0, retry=0):
        self.tests, self.alone, self.tries, self.retry = tests, alone, tries, retry


class Output:
    """What a process printed in one unit (or, once it ended, after its last), in subprocess.run's shape, for
    instrument.py's parse_run, incomplete and tail. .stderr is all the process wrote so far, joined when it is read."""

    def __init__(self, worker, returncode, died, text):
        self.worker, self.returncode, self.died, self.stdout = worker, returncode, died, text
        self.timed_out, self.seconds, self.marks, self.sent = worker.timed_out, worker.seconds, worker.marks, worker.sent
        self.threads = worker.core.thread_dump_tests(worker.dump) if worker.dump else ""

    @property
    def stderr(self):
        return "".join(self.worker.proc.err)


class Worker:
    """One --test-worker process: request() gives it a unit and reads what it prints until that unit's end line (or
    the end of its output, if it died), end() closes its stdin and waits for it. For accounting.py a process has its
    worker's slot from its first unit (or the listing, a turn of its own) to leave(): its exit, or sooner when the worker
    goes on with another process while this one finishes or waits (Run.park)."""

    def __init__(self, core, args, slots=()):
        """[slots]: instrument.py's slots_ahead() for one booted ahead."""
        self.core, self.nonce, self.slots = core, os.urandom(12).hex(), slots
        self.proc = core.spawn(*args, pooled="--test-worker", booted=slots[0].release if slots else None)
        self.units = self.tests = 0  # units finished; tests started
        self.first = None  # when it was given its first unit (monotonic)
        self.ran, self.failed = [], []  # every test it was given, and its failed results
        self.cpu_ms, self.shares = None, []  # its CPU at the last unit's end; [(tests it ran, CPU seconds)] of each unit
        self.turn, self.listed = None, False  # its turn in a slot: [since, {test: [start, end]}, listing]; it listed the suite
        self.deps, self.lines = [], []
        self.seconds, self.marks = {}, {}
        self.timed_out, self.dump, self.in_dump = None, [], False
        self.progress, self.busy = time.monotonic(), False
        self.quit_sent, self.dumped, self.over = threading.Event(), threading.Event(), threading.Event()
        self.ended = None
        if core.TEST_TIMEOUT > 0:
            threading.Thread(target=self.watchdog, daemon=True).start()

    def watchdog(self):
        """--test-timeout, as instrument.py's apksim() does it, while a unit (or the process's end) is awaited."""
        limit = self.core.TEST_TIMEOUT
        while not self.over.wait(min(1.0, limit / 4)):
            if self.busy and time.monotonic() - self.progress > limit:
                self.timed_out = limit
                self.quit_sent.set()
                try:
                    self.proc.p.send_signal(signal.SIGQUIT)
                except ProcessLookupError:
                    pass
                self.dumped.wait(5)
                self.proc.kill()
                return

    def read(self, end=None):
        """Reads the process's output up to the line that starts with [end] (the rest of that line), or to its end
        (None). The tests' blocks go to .lines, their times to .seconds and .marks."""
        block, started = {}, {}
        for line in self.proc.p.stdout:
            if self.quit_sent.is_set() and (self.in_dump or line.startswith("Full thread dump")):
                self.in_dump = not line.startswith("JNI global refs")
                self.dump.append(line.rstrip("\n"))
                if not self.in_dump:
                    self.dumped.set()
                continue
            if end and line.startswith(end):
                return line[len(end):].strip()
            if line.startswith(affected.PREFIX):
                self.deps.append(line)
                continue
            if line.startswith("APKSIM_EXIT: "):
                continue
            self.lines.append(line)
            m = re.match(r"INSTRUMENTATION_STATUS: (class|test)=(.*)", line)
            if m:
                block[m[1]] = m[2].rstrip("\n")
            elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
                now = time.time()
                self.progress = time.monotonic()
                t = (block.get("class"), block.get("test"))
                if line.split(": ")[1].strip() == "1":
                    started[t] = now
                    self.marks[t] = [now, None]
                elif t in started:
                    self.seconds[t] = now - started.pop(t)
                    self.marks[t][1] = now
                block = {}
            elif (t := self.core.ahead_test(line)) is not None:
                self.progress = time.monotonic()
                self.core.note_ahead(self.marks, t)
        self.dumped.set()
        return None

    def leave(self):
        """The process has a slot no longer."""
        if self.turn:
            (since, tests, listing), self.turn = self.turn, None
            self.core.ACCOUNT.ran(since, time.time(), tests, listing)

    def request(self, pairs, listing=False):
        """Runs one unit, its -e arguments [pairs] (or lists the suite: [listing]): its output as instrument.py reads a process's (.stdout, .seconds,
        .returncode ...). One that the process finished ends as a run does (INSTRUMENTATION_CODE), so it accounts for its
        tests in the same way; else the process is over, and .died."""
        self.lines, self.seconds, self.marks = [], {}, {}
        number = self.units + 1
        body = "".join(f"{k}\0{v}\0" for k, v in pairs).encode("utf-8")
        self.progress, self.busy = time.monotonic(), True
        self.first = self.first or self.progress
        self.sent = time.time()
        self.turn, self.listed = self.turn or [self.sent, {}, listing], self.listed or listing
        try:  # (a process still booting reads it later; one that died is seen as its output ends)
            self.proc.p.stdin.buffer.write(f"UNIT {self.nonce} {number} {len(body)}\n".encode() + body)
            self.proc.p.stdin.buffer.flush()
        except (OSError, ValueError):
            pass
        done = self.read(f"APKSIM_UNIT: {self.nonce} {number} ")
        if done is None:
            self.turn[1].update(self.marks)  # (a test still running: to the process's end)
            return self.end()
        self.busy, self.units = False, number
        cpu = [int(n) for n in done.split() if n.isdigit()]  # (-1: not known)
        self.unit_cpu, self.cpu_ms = ((cpu[1] - cpu[0]) / 1000, cpu[1]) if len(cpu) == 2 else (None, None)
        now = time.time()
        self.turn[1].update({t: [m[0], m[1] or now] for t, m in self.marks.items()})
        if listing:
            self.leave()
        return Output(self, 0, False, "".join(self.lines).rstrip("\n") + "\nINSTRUMENTATION_CODE: -1\n")

    def end(self):
        """Ends the process (no more units: it finishes its run) and waits for it. .cpu is its CPU seconds."""
        core, p = self.core, self.proc.p
        if self.ended:
            return self.ended
        if not self.busy:
            self.lines, self.progress, self.busy, self.sent = [], time.monotonic(), True, time.time()
        try:
            p.stdin.close()
        except (OSError, ValueError):
            pass
        self.read()
        cpu = core.wait_cpu(p)
        self.leave()
        self.over.set()
        self.proc.reader.join()
        for pipe in (p.stdout, p.stderr):  # (now, not when this object is collected: a run may go through hundreds)
            pipe.close()
        self.proc.after_exit([self.timed_out] if self.timed_out else [])
        r = self.ended = Output(self, p.returncode, True, "".join(self.lines))
        r.cpu = cpu
        if self.deps:
            core.RECORDED.append(self.deps)
        for said in re.findall(r"^\[apksim\] system limits: the app has .*\n(?:\[apksim\]   .*\n)*", r.stderr, re.M)[-2:]:
            core.warn(said.rstrip("\n"))
        return r


def outcome(core, tests, r):
    """What a process's output [r] says of the unit [tests] it was given: (results as instrument.py's, the tests it gave
    none). A test whose class failed at class level (@BeforeClass) gets that failure, as in a group; one that was
    running when the process ended fails, and only those that never started are left over."""
    got, running = core.parse_run(r.stdout)
    by_test, classes = {}, {}
    for c, m, s, st in got:
        if m in (None, "null"):
            classes.setdefault(c, (s, st))
        else:
            by_test.setdefault((c, m), (s, st))
    stuck, out, left, stood_in = set(core.unfinished(r.stdout)), [], [], set()
    for t in tests:
        sec = r.seconds.get(t, 0.0)
        if t in by_test:
            out.append((t[0], t[1], *by_test[t], sec))
        elif t in stuck:
            head = (f"timed out after {r.timed_out:g} s while this test was running: no test started or ended for that "
                    "long (--test-timeout), so instrument.py killed the apksim process" if r.timed_out and t == running
                    else f"apksim exited ({r.returncode}) while this test was running" if r.died and t == running
                    else "apksim reported no end for this test: it started, and the run went on to other tests")
            out.append((t[0], t[1], "failed", head + ":\n" + core.tail(r),
                        time.time() - r.marks[t][0] if t in r.marks else sec))
        elif t[0] in classes:
            out.append((t[0], t[1], *classes[t[0]], sec))
            stood_in.add(t[0])
        else:
            left.append(t)
    # A class-level failure beside results for every test (@AfterClass): an entry of its own, as one process reports it.
    out += [(c, "null", s, st, 0.0) for c, (s, st) in classes.items() if c not in stood_in and any(c == t[0] for t in tests)]
    return out, left


def plan(core, tests, timings, a, alone):
    """The suite's units, in the order they are handed out. A unit is a class's tests in the suite's order, cut at
    --group-size tests (10 when nothing is measured) or, with --timings, at --group-seconds (default: a twelfth of a
    worker's share of the run), so that no single class holds the end of the run. With timings the longest come first;
    without, the suite's order. A test of --isolate-classes is a unit and a process of its own; those cost a boot each,
    so without timings they come first.

    --shards N --shard I: the suite is cut and shared out first, by nothing that is this machine's own (--workers and
    --recycle-tests may differ between machines, and a test must still be in exactly one share), and the share is then
    cut again for the workers here."""
    single = [t for t in tests if any(rx.search(t[0] or "") for rx in alone) and t not in core.IGNORED]
    apart = set(single)
    rest = [t for t in tests if t not in apart]
    known = sorted(timings.values())
    median = known[len(known) // 2] if known else 1.0

    def cut(of, parts, most=0):
        """[of] in units of at most a [parts]th of their time (with --timings) and [most] tests (0: any number)."""
        seconds = a.group_seconds or (max(1.0, sum(timings.get(t, median) for t in of) / parts) if timings else 0)
        size = a.unit_tests or (len(of) + 2 if timings else UNIT_TESTS)
        size = min(size, most) if most else size
        return core.plan_units(of, timings, size, seconds, []) if size > 1 else [[t] for t in of]

    def cost(u):
        return sum(timings.get(t, median + (ALONE_SECONDS if u.alone else 0)) for t in u.tests)

    if a.shards > 1:  # this machine's share: whole units, by measured time (by count without)
        units = [Unit([t], alone=True) for t in single] + [Unit(u) for u in cut(rest, a.shards * UNITS_PER_MACHINE)]
        lists, totals = [[] for _ in range(a.shards)], [0.0] * a.shards
        for u in sorted(units, key=lambda u: -cost(u)):  # (stable: ties in suite order, the same on every machine)
            i = min(range(a.shards), key=lambda k: (totals[k], k))
            lists[i].append(u)
            totals[i] += cost(u)
        mine = {t for u in lists[a.shard] for t in u.tests}
        single, rest = [t for t in single if t in mine], [t for t in rest if t in mine]
        print(f"{a.shards} shards of whole units by " + ("measured time" if timings else "count") + ", predicted "
              + ", ".join(f"{t:.0f} s" for t in totals) + f"; running shard {a.shard}", file=sys.stderr)
    units = [Unit([t], alone=True) for t in single] \
        + [Unit(u) for u in cut(rest, a.workers * UNITS_PER_WORKER, a.recycle_tests)]
    return sorted(units, key=lambda u: -cost(u)) if timings else units  # (stable: ties in suite order)


class Run:
    """A --workers run. With APKSIM_JOBS (capacity.py) each worker has a slot of the machine's budget while it has work:
    from its first process's start, over the units and the processes that follow one another, until the queue is empty. One
    that cannot have a slot yet waits for it with no unit in hand, from the start of the run (a process boots as soon as
    it has one, while the suite is still being listed), and gives up when the others have emptied the queue."""

    def __init__(self, core, a, passthrough):
        self.core, self.a = core, a
        self.args = (a.app, a.test, core.isolated_args(a), passthrough)
        self.lock = threading.Condition(threading.RLock())
        self.queue, self.flying = collections.deque(), 0  # units to hand out; units being run
        self.results, self.extra = {}, []  # {test: its result}; entries that are no test's ("(run)", Class#null)
        self.first_failure = {}  # --retry-isolated: {test: the first line of its failure in a shared process}
        self.live = [None] * a.workers  # each worker's process now
        self.numbers = [0] * a.workers  # how many processes each has had
        self.slots = [None] * a.workers  # with APKSIM_JOBS: each worker's slot
        self.asked = [None] * a.workers  # since when one has gone without (time.time())
        self.listing, self.needed, self.units_at = False, a.workers, None  # no units yet; workers there is work for; when units came
        self.boarding = {}  # {worker: the thread that gets it a slot and a process while the suite is listed}
        self.spares, self.processes, self.started = collections.deque(), 0, []  # .started: those not ended yet
        self.barren = {}  # {class: how many processes ended in it with no result, since it gave one}
        self.silent = set()  # the classes of the processes that ended with no result, since any unit gave one
        self.broken = None  # the error of this script's own (a process that could not be started) that ended the run
        self.enders, self.idle_at = collections.deque(), [None] * a.workers
        self.spare_limit = a.workers if a.prewarm == "on" else 0 if a.prewarm == "off" else int(a.prewarm)

    # ------------------------------------------------------------ processes

    def hold(self, w, wait=True):
        """Whether worker [w] has its slot of APKSIM_JOBS: waited for as long as the queue holds a unit, or will, or not
        at all. What goes by before there are units keeps no work back, and is no wait for accounting.py."""
        gates = self.core.GATES
        if not gates or self.slots[w]:
            return True
        self.asked[w] = self.asked[w] or time.time()
        # (the queue is read without the lock, which top_up holds around a call of the gate)
        self.slots[w] = gates[0].take(wanted=lambda: self.wants(w)) if wait else gates[0].try_take()
        if wait or self.slots[w]:
            now = time.time()
            since = max(self.asked[w], self.units_at or now)
            self.core.waited(since, max(0.0, now - since))
            self.asked[w] = None
        return bool(self.slots[w])

    def wants(self, w):
        return bool((self.listing or self.queue) and w < self.needed and not self.broken)

    def board(self, w):
        """While the suite is listed (on a machine's first run the APKs' caches are filled first: seconds): waits for worker
        [w]'s slot, and boots its process on it."""
        try:
            if self.hold(w):
                if self.wants(w):
                    self.live[w] = self.take_process(w)
                else:
                    self.let_go(w)
        except BaseException as e:
            self.fail(e)

    def boarded(self, w):
        if w in self.boarding:
            self.boarding[w].join()

    def let_go(self, w):
        slot, self.slots[w] = self.slots[w], None
        if slot:
            slot.release()

    def start(self, fills=False, slots=()):
        """Starts a process. [fills]: it fills the APKs' caches (--prepare) while it boots, and lists the suite. [slots]:
        Worker's."""
        app, test, pairs, options = self.args
        proc = Worker(self.core, (app, test, pairs, options + ["--prepare"] if fills else options), slots)
        with self.lock:
            self.processes += 1
            self.started.append(proc)
        return proc

    def take_process(self, w, fills=False):
        """A process for worker [w]: one booted ahead, else a new one (which [fills] the caches: start())."""
        with self.lock:
            proc = self.spares.popleft() if self.spares else None
            self.numbers[w] += 1
        if proc:
            self.unpark(proc)  # (the worker's own slot covers what is left of its boot)
        proc = proc or self.start(fills)
        proc.name = (w + 1, self.numbers[w])
        return proc

    def park(self, w, proc):
        """Worker [w]'s process [proc] waits, idle, while a process of its own runs the worker's next test: that one has the
        slot's time, for accounting.py, and with APKSIM_JOBS this one needs a place among the waiting processes of every
        run, as one booted ahead does. With none free it ends, and the worker starts another when it needs one."""
        proc.leave()
        if not self.core.GATES or proc.slots:
            return
        place = self.core.GATES[1].try_take()
        if place:
            proc.slots = (place,)
        else:
            self.live[w] = None
            self.retire(proc)

    def unpark(self, proc):
        """[proc] gets work: it gives back what it held to boot ahead, or to wait."""
        self.core.release(proc.slots)
        proc.slots = ()

    def worn(self, proc, more=0):
        """Whether --recycle-tests or --recycle-seconds ends [proc] before [more] more tests."""
        a = self.a
        return bool(proc.tests and (a.recycle_tests and proc.tests + more > a.recycle_tests
                                    or a.recycle_seconds and time.monotonic() - proc.first >= a.recycle_seconds))

    def top_up(self):
        """Boots the processes that will be needed soon, at most --prewarm of them waiting at once: one for each unit
        that gets its own, and one for each worker past half of what --recycle-* gives it, while the queue holds more
        than the processes up now can take."""
        a = self.a
        with self.lock:
            soon = sum(1 for u in self.queue if u.alone)
            rest = sum(len(u.tests) for u in self.queue if not u.alone)
            now, half, room = time.monotonic(), 0, 0
            for proc in self.live:
                if proc:
                    half += bool(a.recycle_tests and proc.tests * 2 >= a.recycle_tests or a.recycle_seconds and proc.first
                                 and (now - proc.first) * 2 >= a.recycle_seconds)
                    room += max(0, a.recycle_tests - proc.tests)
            if a.recycle_tests:
                half = min(half, max(0, -(-(rest - room) // a.recycle_tests)))
            want = min(self.spare_limit, soon + (half if rest else 0)) - len(self.spares)
            for _ in range(max(0, want)):
                slots = self.core.slots_ahead()
                if slots is None:  # (APKSIM_JOBS has no slot to spare: the next one boots on its worker's)
                    return
                try:
                    self.spares.append(self.start(slots=slots))
                except OSError as e:  # (no room for one more process now: the run can do without it)
                    self.core.release(slots)
                    self.spare_limit = 0
                    self.core.warn(f"instrument.py: no process could be started ahead ({e}): each starts when it is needed")
                    return

    def end(self, proc):
        r = proc.end()
        self.core.release(proc.slots)  # (those of one booted ahead that got no work)
        with self.lock:
            if proc in self.started:
                self.started.remove(proc)
        return r

    def retire(self, proc, last=None):
        """Ends [proc] (it finishes its run and exits) while its worker goes on with the next one, in the same slot, unless as
        many as there are workers are still at that: then the one that has been longest is waited for. [last]: the worker
        instead, when it gets no other, whose slot is then free."""
        proc.leave()

        def close():
            try:
                self.close(proc)
            except BaseException as e:
                self.fail(e)
            if last is not None:
                self.let_go(last)
        t = threading.Thread(target=close)
        t.start()
        with self.lock:
            self.enders.append(t)
            first = self.enders.popleft() if len(self.enders) > self.a.workers else None
        if first:
            first.join()

    def close(self, proc, blamed=False):
        """Waits for [proc] to end, and settles what is the process's and no unit's: its CPU seconds (a unit's over its
        tests, the rest, the boot's, listing's and exit's, over all it ran; none when the process's are not known, as a
        container's), its peak memory when it ran one test and nothing else, and, when it did not end well with no test to put that on
        ([blamed]: there is one), a failed "(run)" entry, as one process gets."""
        core, r = self.core, self.end(proc)
        did = [t for tests, _ in proc.shares for t in tests]
        if r.cpu is not None and did:
            peak = core.ACCOUNT.peak_mb(proc.proc.p) if len(did) == 1 and not proc.listed else None
            rest = max(0.0, r.cpu - sum(sec for _, sec in proc.shares))
            for tests, sec in proc.shares + [(did, rest)]:
                for t in tests:
                    core.CPU.setdefault(t, []).append(([sec, peak], len(tests)))
        if blamed or not proc.ran:
            return
        why = core.incomplete(r, proc.failed)
        if why:
            worker, process = proc.name
            with self.lock:
                self.extra.append(("(run)", f"incomplete (worker {worker}, process {process})", "failed",
                                   why + ":\n" + core.tail(r), None))

    # ------------------------------------------------------------ units

    def next_unit(self):
        """The next unit, or None when the queue is empty now."""
        with self.lock:
            if self.broken or not self.queue:
                return None
            self.flying += 1
            return self.queue.popleft()

    def more(self):
        """Waits until there is a unit to take (one being run may put some back), or no more will come: whether there is."""
        with self.lock:
            while not self.broken and not self.queue and self.flying:
                self.lock.wait()
            return bool(self.queue) and not self.broken

    def settle(self, unit, results, left, proc, r):
        """Files a unit's [results]; what is [left] of it, and its failures to retry, go back in the queue."""
        a, cls, limit = self.a, unit.tests[0][0], max(2, self.a.workers)
        with self.lock:
            for res in results:
                t = (res[0], res[1])
                if res[1] in (None, "null"):  # (one entry a class, whichever of its slices it failed in)
                    if not any((x[0], x[1]) == t for x in self.extra):
                        self.extra.append(res)
                    continue
                if res[2] == "failed" and a.retry_isolated and (not unit.alone or unit.retry):
                    if not unit.retry:
                        self.first_failure[t] = ((res[3] or "").strip().splitlines() or [""])[0]
                    if unit.retry < a.retry_isolated:
                        self.queue.append(Unit([t], alone=True, retry=unit.retry + 1))
                if unit.retry:
                    self.core.RETRIED[t] = (unit.retry, self.first_failure.get(t, ""))
                    if res[2] != "failed" and self.core.ENGINE != "art":
                        forget_failure(self.core, a, t)
                self.results[t] = res
            if results:
                self.barren.pop(cls, None)
                self.silent.clear()
            elif r.died:
                self.barren[cls] = self.barren.get(cls, 0) + 1
                self.silent.add(cls)
            # What is given up: every test left once processes end with no result in one class after another (none gets
            # as far as a test any more), or only this class's, if they do in it alone (an exit in its @BeforeClass).
            everything = len(self.silent) > limit
            if everything or self.barren.get(cls, 0) > limit:
                given_up = [u for u in self.queue if everything or u.tests[0][0] == cls]
                left = left + [t for u in given_up for t in u.tests if t not in self.results]
                self.queue = collections.deque(u for u in self.queue if u not in given_up)
                tries = 2
            else:
                tries = 0 if results else unit.tries + 1
            if left and tries >= 2:  # (given to two processes and never run, or given up)
                why = self.core.incomplete(r, self.core.parse(r.stdout)) or f"exit {r.returncode}"
                for t in left:
                    self.results[t] = (t[0], t[1], "failed", f"not run: the apksim process started for it gave it no "
                                                             f"result ({why}):\n" + self.core.tail(r), 0.0)
            elif left:
                again = Unit(left, unit.alone, tries, unit.retry)
                if results:
                    self.queue.appendleft(again)
                else:  # (at the end: if other classes' processes end the same way, that shows sooner)
                    self.queue.append(again)
            self.flying -= 1
            self.lock.notify_all()

    def run_unit(self, proc, unit):
        core, start = self.core, time.time()
        names = ",".join(f"{core.escape_selector(c)}#{core.escape_selector(m)}" for c, m in unit.tests)
        fresh = not proc.ran
        if unit.retry and core.ENGINE == "art":
            core.prepare_art_retry(self.a, *unit.tests[0])
        r = proc.request([("class", names)])
        results, left = outcome(core, unit.tests, r)
        if unit.alone:  # (its time is its process's, as --isolate reports it: what --timings must plan for)
            results = [(*res[:4], time.time() - start) for res in results]
        began = [t for t in r.marks if t in set(unit.tests)]  # in the order they started
        worker, process = proc.name
        for t in began:
            proc.tests += 1
            PLACED.setdefault(t, (worker, process, proc.units + r.died, proc.tests))
        if fresh and began and r.marks[began[0]][1]:
            core.PHASES[began[0]] = (r.marks[began[0]][0] - r.sent, r.seconds[began[0]], 0.0)
        proc.ran += unit.tests
        ran = [t for t in unit.tests if t not in left]
        if not r.died:
            proc.shares.append((ran, proc.unit_cpu or 0.0))
        elif r.cpu is not None and (proc.cpu_ms is not None or not proc.shares):  # all since the last unit: this one's
            proc.shares.append((ran, max(0.0, r.cpu - (proc.cpu_ms or 0) / 1000)))
        else:
            proc.shares.append((ran, 0.0))
        failed = [res for res in results if res[2] == "failed"]
        proc.failed += failed
        n = len(results)
        print(f"  worker {worker}" + (f" (process {process})" if process > 1 else "") + f": {unit.tests[0][0]}, "
              f"{n} test{'' if n == 1 else 's'}" + (" alone" if unit.alone else "") + f" in {time.time() - start:.1f} s"
              + (f", {len(failed)} failed" if failed else "")
              + (f"; the process {'timed out' if r.timed_out else f'exited ({r.returncode})'}"
                 + (f", {len(left)} tests left run elsewhere" if left else "") if r.died else ""), file=sys.stderr)
        if r.died:
            # The test that was running has it. One that died with none running (between tests, or at start-up) fails the
            # run with an entry of its own, though its tests may all pass elsewhere.
            self.close(proc, blamed=bool(set(core.unfinished(r.stdout)) & set(unit.tests)))
        self.settle(unit, results, left, proc, r)
        return not r.died

    def fail(self, e):
        """An error of this script's own, such as a process that cannot be started: no unit is handed out any more, the
        ones being run are finished, and go() reports the tests that then have no result as failed."""
        with self.lock:
            self.broken = self.broken or e
            self.lock.notify_all()

    def work(self, w):
        """Worker [w]'s thread."""
        self.boarded(w)
        try:
            self.take_units(w)
        except BaseException as e:
            self.fail(e)

    def give_up(self, tests):
        """After fail(): ends every process still up, and files a failed entry for the error and for each of [tests]
        that has no result, so that the ones reported before it are kept."""
        e = self.broken
        for proc in self.started:
            if not proc.ended:
                proc.proc.kill()
        said = "".join(traceback.format_exception(type(e), e, e.__traceback__))
        self.extra.append(("(run)", "incomplete (workers)", "failed", f"instrument.py could not go on: {e}:\n{said}", None))
        for t in tests or ():  # (None: the first processes could not all be started, so nothing was listed)
            if t not in self.results:
                self.results[t] = (t[0], t[1], "failed", f"not run: instrument.py could not go on: {e}", 0.0)
        self.core.warn(f"the run ended early: {e}")

    def take_units(self, w):
        while True:
            unit = self.next_unit() if self.hold(w) else None
            if unit is None:
                proc, self.live[w] = self.live[w], None
                if proc:  # nothing to hand it: it need not wait for what another worker may put back
                    self.close(proc)
                self.let_go(w)
                self.idle_at[w] = time.time()
                if not self.more():
                    return
                continue
            with self.lock:
                HANDED[0] += 1
            proc = self.live[w]
            if unit.alone:
                if proc and not proc.units:  # its own has done nothing yet, not even the listing
                    self.live[w] = None
                else:
                    if proc:
                        self.park(w, proc)
                    proc = self.take_process(w)
                self.top_up()
                if self.run_unit(proc, unit):
                    self.close(proc)
                continue
            if proc and self.worn(proc, len(unit.tests)):
                self.retire(proc)
                proc = None
            proc = self.live[w] = proc or self.take_process(w)
            self.unpark(proc)
            self.top_up()
            if not self.run_unit(proc, unit):
                self.live[w] = None

    def list_suite(self, fills):
        """The suite's tests, listed by the first worker before its first unit: no process for that alone, and the
        others boot meanwhile. [fills]: it was started to fill the APKs' caches too, which its listing waits for, so both
        are one turn for accounting.py. None (with a failed entry) if it did not list them."""
        core, a, proc = self.core, self.a, self.live[0]
        pairs = [kv for kv in a.e if kv[0] in ("class", "package")] + [("log", "true"), ("apksimListIgnored", "true")]
        r = proc.request(pairs, listing=True)
        if fills:
            late = time.monotonic() + 2  # (what it says of the fill comes before the listing's end, but on stderr)
            while "[apksim] prepare: " not in r.stderr and not r.died and time.monotonic() < late:
                time.sleep(0.01)
            if not core.prepared(r) or core.fill_failed(r):  # (an apksim that does not know --prepare): without it
                self.end(proc)
                proc = self.live[0] = self.take_process(0)
                r = proc.request(pairs, listing=True)
        listed = core.parse(r.stdout)
        why = core.incomplete(r, listed)
        if why:
            self.live[0] = None
            self.end(proc)
            sys.stderr.write(r.stderr[-4000:])
            self.extra.append(("(listing)", "incomplete", "failed", why + ":\n" + r.stderr[-4000:], None))
            return None
        listed = core.listed_tests(listed)
        core.IGNORED.update((c, m) for c, m, s, _ in listed if s == "ignored")
        return list(dict.fromkeys((c, m) for c, m, _, _ in listed))  # (a class with two errors lists two of one name)

    def recalled(self, tests, alone):
        return self.core.recalled(self.a, tests, lambda t: any(rx.search(t[0] or "") for rx in alone))

    def go(self, tests, timings, units=None):
        """Runs [tests] (None: the suite, listed here), or [units] as they are."""
        a, start, alone = self.a, time.time(), [re.compile(rx) for rx in self.a.isolate_classes]
        if tests is not None:
            units = units or plan(self.core, tests, timings or self.recalled(tests, alone), a, alone)
            if not units:  # (no test affected, or a machine's share that is empty)
                return []
        fills = tests is None and self.core.prepares(a)  # (else the process that listed them has filled the caches)
        self.listing = tests is None
        try:
            for w in range(min(a.workers, len(units)) if units else a.workers):
                if w == 0 and self.core.GATES:  # (this run's first slot: whatever the queue holds)
                    asked = time.time()
                    self.slots[0] = self.core.GATES[0].take()
                    self.core.waited(asked, time.time() - asked)
                if self.hold(w, wait=False):  # (else its thread waits for one)
                    self.live[w] = self.take_process(w, fills and w == 0)
        except Exception as e:  # (no launcher, or no processes or files left: reported as a later start's failure is)
            self.fail(e)
        try:
            if tests is None and not self.broken:
                self.boarding = {w: threading.Thread(target=self.board, args=(w,)) for w in range(a.workers) if not self.live[w]}
                for t in self.boarding.values():
                    t.start()
                tests = self.list_suite(fills)
                units = plan(self.core, tests, timings or self.recalled(tests, alone), a, alone) if tests is not None else []
                print(f"the suite was listed after {time.time() - start:.1f} s", file=sys.stderr)
        finally:
            self.needed, self.units_at = min(a.workers, len(units or ())), time.time()
            self.queue.extend(units or ())
            self.listing = False  # (last: a worker in line for a slot sees the queue filled)
        if units:
            own = sum(1 for u in units if u.alone)
            recycle = [f"{a.recycle_tests} tests"] if a.recycle_tests else []
            recycle += [f"{a.recycle_seconds:g} s"] if a.recycle_seconds else []
            print(f"{sum(len(u.tests) for u in units)} tests in {len(units)} units"
                  + (f" ({own} of them a test in a process of its own)" if own else "") + f", {a.workers} workers"
                  + (f", each process for up to {' or '.join(recycle)}" if recycle else ""), file=sys.stderr)
            threads = [threading.Thread(target=self.work, args=(w,)) for w in range(self.needed)]
            for t in threads:
                t.start()
            for w in range(self.needed, a.workers):  # more workers than units: their processes and slots are free now
                self.boarded(w)
                proc, self.live[w] = self.live[w], None
                if proc:
                    self.retire(proc, last=w)
            for t in threads:
                t.join()
            ends = [t for t in self.idle_at if t] or [time.time()]
            print(f"{a.workers} workers ran {HANDED[0]} units in {self.processes} processes; the first was out of work "
                  f"{max(ends) - min(ends):.1f} s before the last ({time.time() - start:.1f} s in all)", file=sys.stderr)
        for t in list(self.boarding.values()) + list(self.enders):
            t.join()
        if self.broken:
            self.give_up(tests)
        unused = list(self.started)  # (and, after fail(), any that nobody waited for)
        for proc in unused:  # (all told at once, then waited for)
            try:
                proc.proc.p.stdin.close()
            except (OSError, ValueError):
                pass
        for proc in unused:
            self.end(proc)
        for w in range(a.workers):
            self.let_go(w)
        order = {t: i for i, t in enumerate(tests or ())}
        return [self.results[t] for t in sorted(self.results, key=lambda t: order.get(t, len(order)))] + self.extra


def forget_failure(core, a, t):
    """A retry that passed: the failed attempt's bundle and movie go, as after a group's (instrument.py's retry)."""
    for d in (a.bundles_local or a.bundles, a.record_local or a.record_dir):
        if not d:
            continue
        path = core.bundle_path(d, *t)
        if path is None:
            continue
        shutil.rmtree(path, ignore_errors=True)
        for ext in (".avi", ".mp4", ".json"):
            try:
                os.remove(path + ext)
            except OSError:
                pass


def check(p, a, argv):
    """What --workers cannot be combined with (before any process starts); ends with a usage error."""
    a.unit_tests, a.group_size = a.group_size, 1 if a.group_size is None else a.group_size  # (None: the cut is ours)
    given = [x.split("=")[0] for x in argv if x.startswith("-")]  # (argparse takes a long option's start for it)
    if a.replay_worker and not a.workers:
        a.workers = 1
    if not a.workers:
        if a.workers is not None:
            p.error("--workers N: at least 1")
        if a.recycle_tests or a.recycle_seconds:
            p.error("--recycle-tests and --recycle-seconds need --workers N")
        return
    # A class that cannot run (initializationError) fails the run, as in one process or in --shards: a worker shares its
    # process as they do. (--isolate and the balanced shards leave it out, as the orchestrator does.)
    a.keep_class_errors = True
    if a.workers < 0 or a.recycle_tests < 0 or a.recycle_seconds < 0:
        p.error("--workers, --recycle-tests and --recycle-seconds: not negative")
    if a.isolate:
        p.error("--workers keeps processes up and --isolate gives each test its own: give one of them "
                "(--workers with --isolate-classes REGEX isolates some classes)")
    for option, why in (("-j", "--workers N is how many processes run at once"),
                        ("--run-ignored", "a worker reports @Ignore'd tests as it comes to them, with no process for them"),
                        ("--reap-early", "a worker's process ends once, not after each test"),
                        ("--exit-marks", "a worker's process ends once, not after each test"),
                        ("--order", "units start longest first with --timings, else in the suite's order")):
        if any(g == option or len(g) > 2 and option.startswith(g) or option == "-j" and re.fullmatch(r"-j\d+", g) for g in given):
            p.error(f"{option} does not go with --workers: {why}")
    if a.shards > 1 and a.shard is None:
        p.error("--shards with --workers splits the tests over machines, and each runs its own: give --shard I")
    for key in ("log", "apksimOrder"):
        if any(k == key for k, _ in a.e):
            p.error(f"-e {key} does not go with --workers: it is an argument of one process's run")
    if a.replay_worker:
        if a.workers != 1 or a.shards > 1 or a.affected_by or a.recycle_tests or a.recycle_seconds or a.isolate_classes \
                or a.retry_isolated:
            p.error("--replay-worker runs one worker's tests in one process: no --workers, --shards, --affected-by, "
                    "--recycle-*, --isolate-classes or --retry-isolated with it")


def replay_units(p, xml, test):
    """--replay-worker XML Class#method: the units that the run which wrote [xml] gave the process [test] ran in, in
    order, up to that test."""
    placed = {}
    for case in ET.parse(xml).getroot().iter("testcase"):
        props = {q.get("name"): q.get("value") for q in case.iter("property")}
        if "apksim.worker_position" in props:
            placed[(case.get("classname"), case.get("name"))] = tuple(
                int(props["apksim." + k]) for k in ("worker", "worker_process", "worker_unit", "worker_position"))
    at = placed.get(tuple(test.split("#", 1)))
    if not at:
        p.error(f"--replay-worker: {xml} does not say which worker ran {test} (an --xml of a --workers run does)")
    units = collections.OrderedDict()
    for t, (worker, process, unit, position) in sorted(placed.items(), key=lambda kv: kv[1]):
        if (worker, process) == at[:2] and position <= at[3]:
            units.setdefault(unit, []).append(t)
    return [Unit(u) for u in units.values()]


def run(core, p, a, passthrough, tests, timings):
    """instrument.py --workers: the results of [tests] (None: the suite as a.e names it), in the suite's order."""
    if a.replay_worker:
        units = replay_units(p, *a.replay_worker)
        return Run(core, a, passthrough).go([t for u in units for t in u.tests], {}, units)
    return Run(core, a, passthrough).go(tests, timings)


def properties(test):
    """A test's JUnit properties: which worker and which of its processes ran it, in which unit and as which test there."""
    at = PLACED.get(test)
    return "".join(f'<property name="apksim.{k}" value="{v}"/>' for k, v in
                   zip(("worker", "worker_process", "worker_unit", "worker_position"), at)) if at else ""


def notes(results, bundles, xml):
    """For each failed test that other tests ran before in its worker: how to run it after them again, in its bundle
    (worker.txt, with their names) and, once for the run, on stderr."""
    shown = False
    for c, m, s, *_ in results:
        at = PLACED.get((c, m))
        if s != "failed" or not at or at[3] < 2:
            continue
        before = sorted((v[2:], t) for t, v in PLACED.items() if v[:2] == at[:2] and v[3] < at[3])
        command = f"instrument.py APP.apk TEST.apk --replay-worker {xml or 'XML'} '{c}#{m}'"
        if (c, m) in bundles:
            with open(os.path.join(bundles[(c, m)], "worker.txt"), "w") as f:
                f.write(f"{c}#{m} ran as test {at[3]} of process {at[1]} of worker {at[0]}. repro.sh runs it alone; after the "
                        f"same tests in one process:\n  {command}\n(XML: that run's --xml, and the run's own options)\n\n"
                        "The tests before it, in order:\n" + "".join(f"{bc}#{bm}\n" for _, (bc, bm) in before))
        if not shown:
            shown = True
            print(f"\nto run a failed test again after the tests its worker ran before it:\n  {command}", file=sys.stderr)
