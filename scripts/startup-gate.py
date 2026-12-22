#!/usr/bin/env python3
"""Startup-time gate: launches one APK with two apksim installs, a fixed anchor and the build under test, and fails
when the build under test starts slower than its budget allows (docs/startup-gate.md).

Usage: startup-gate.py --base DIR --head DIR --apk APK [--config FILE] [--runs N] [--json OUT] [--summary FILE]
       [--base-home DIR] [--head-home DIR]
       startup-gate.py --self-test   (the decision rules on synthetic numbers)

DIR is an apksim folder (a source checkout or an unpacked release); --*-home sets its APKSIM_HOME (state folder).
Both must have a startup cache (scripts/train.sh). Times on a shared CI machine drift by tens of percent between runs,
so the two installs are measured in one job, in rounds whose order is shuffled, and only the ratio between them is
judged: a metric fails when the head's median exceeds the anchor's by more than its budget (`max_slower`, a fraction,
plus `slack_ms`) and a one-sided Mann-Whitney test says the difference is real (p < `alpha`). Rounds come in batches
judged each on its own launches: a metric fails only when two batches are over budget, so one slow stretch of the
machine does not fail a pull request; a batch over its limit, significant or not, is followed by another (at most
three), and a median still over its limit at the end without a second significant batch is reported (not failed) as
inconclusive. A batch need not run all its rounds to pass a metric: with `accept` in the config, a metric is accepted
as soon as its launches so far show, by the same test, that the head is within its limit (p < the `p` of the last step
of `accept` whose `from` this round has reached: less sure is enough late in a batch, whose end passes on the median
alone), and a kind of launch whose metrics are all decided is not measured any more. Only passing is early: failing
takes two whole batches, so a regression is caught about as often as with every round run
(docs/startup-gate.md). Once any launch has failed, nothing is accepted early: a failed launch has no time to compare,
and one that fails now and then must meet every round.
With `--config scripts/footprint-gate.json` (metrics of mode `memory`, budgets `max_larger` and `slack_mb`) the same
rounds measure memory instead: warm launches held still past the instance's idle trim, then `footprint` of the
instance and of the standby that took the launch, both installs launched together (docs/startup-gate.md, "Memory").
Exit status: 0 within budget, 1 over budget, 2 the launches themselves failed or a gated metric had no samples."""
import argparse, concurrent.futures, ctypes, json, math, os, random, re, socket, statistics, subprocess, sys, tempfile, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# (-Dapksim.timing=verbose marks end with the process's CPU so far, "  cpu N ms", since issue 205; older releases'
# do not.)
# A memory launch is held this long past its first frame: the instance trims its heap after 3 s of a still screen.
MEMORY_HOLD = 6
MARK = re.compile(r"^\[apksim\] (\S.*?)\s+(-?\d+) ms(?:\s+cpu\s+-?\d+ ms)?$", re.M)


def installed_state():
    """An installed release's state folder, as the launcher chooses it: ~/Library/Application Support/apksim on a Mac,
    $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere."""
    if sys.platform == "darwin":
        return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "apksim")
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"), "apksim")


def cpu_ticks():
    """Cumulative (busy, idle) CPU ticks of the whole machine, or None where unknown."""
    try:
        if sys.platform == "darwin":
            lib = ctypes.CDLL("/usr/lib/libSystem.dylib")
            lib.mach_host_self.restype = ctypes.c_uint
            info, count = (ctypes.c_uint * 4)(), ctypes.c_uint(4)  # HOST_CPU_LOAD_INFO: user, system, idle, nice
            if lib.host_statistics(lib.mach_host_self(), 3, info, ctypes.byref(count)) != 0:
                return None
            return info[0] + info[1] + info[3], info[2]
        with open("/proc/stat") as f:
            v = [int(x) for x in f.readline().split()[1:]]
        return sum(v) - v[3] - v[4], v[3] + v[4]
    except (OSError, ValueError, AttributeError):
        return None


def cpu_idle(window=0.3):
    """Percent of the machine's CPU time idle over the next `window` seconds (100 where unknown)."""
    a = cpu_ticks()
    time.sleep(window)
    b = cpu_ticks()
    if a is None or b is None or (b[0] + b[1]) == (a[0] + a[1]):
        return 100
    return round(100 * (b[1] - a[1]) / ((b[0] + b[1]) - (a[0] + a[1])))


class Install:
    def __init__(self, name, folder, home):
        self.name, self.folder = name, os.path.abspath(folder)
        self.launcher = os.path.join(self.folder, "apksim")
        self.client = os.path.join(self.folder, "work", "runtime", "apksim-client")
        self.env = dict(os.environ)
        self.env.pop("APKSIM_HOME", None)
        if home:
            self.env["APKSIM_HOME"] = os.path.abspath(home)
            state = self.env["APKSIM_HOME"]
        elif os.path.exists(os.path.join(self.folder, "work", "release")):
            state = installed_state()
        else:
            state = os.path.join(self.folder, "work")
        # The launcher's standby key (see `KEY=` in apksim).
        self.key = self.folder if state == os.path.join(self.folder, "work") else f"{self.folder}:{state}"
        self.sock = subprocess.run([self.client, "sock", self.key, "n"], capture_output=True, text=True,
                                   check=True).stdout.strip()

    def standby_alive(self):
        try:
            pid = open(self.sock + ".pid").read().strip()
            # Empty: a launcher writing its claim this moment (the launcher's own rule: a claim, unless a minute old).
            if not pid:
                return time.time() - os.path.getmtime(self.sock + ".pid") < 60
            os.kill(int(pid), 0)
            return True
        except (OSError, ValueError):
            return False

    def standby_ready(self, deaths, timeout=90):
        """Waits for this install's standby, starting one if there is none or the one booting died (its log is kept in
        `deaths`: a standby that crashes is a finding of its own, but not a startup time)."""
        end = time.time() + timeout
        while time.time() < end:
            if os.path.exists(self.sock):
                return True
            if not self.standby_alive():
                if os.path.exists(self.sock + ".pid"):
                    log = open(self.sock + ".log", errors="replace").read()[-1500:] if os.path.exists(self.sock + ".log") else ""
                    deaths.append(f"{self.name}'s standby died while booting:\n{log}")
                    print(f"  {self.name} standby died while booting: starting another", flush=True)
                    if len(deaths) > 3:
                        return False
                subprocess.run([self.launcher, "--spawn-standby", "n"], env=self.env)
                time.sleep(0.2)
            time.sleep(0.05)
        return False

    def stop_standbys(self):
        subprocess.run([self.launcher, "--stop-standbys"], env=self.env, capture_output=True)  # (a second or so)

    def launch(self, apk, mode, cwd):
        if mode == "memory":
            return self.launch_memory(apk, cwd)
        env = dict(self.env)
        if mode == "cold":
            env["APKSIM_STANDBY"] = "0"
        env["APKSIM_T0"] = str(int(time.time() * 1000))
        try:
            p = subprocess.run([self.launcher, "--headless", "--no-network", "--exit-after-first-frame", apk],
                               capture_output=True, text=True, env=env, cwd=cwd, timeout=180)
        except subprocess.TimeoutExpired as e:
            return None, f"timed out\n{(e.stderr or b'')[-2000:]}"
        marks = {name.strip(): int(ms) for name, ms in MARK.findall(p.stderr)}
        if p.returncode != 0 or "first-frame" not in marks:
            return None, f"exit {p.returncode}\n{p.stderr[-2000:]}"
        # A warm launch must have been taken by a standby, or it measured a cold start.
        if mode == "warm" and "handoff" not in marks:
            return None, "launched cold: no standby took it\n" + p.stderr[-2000:]
        return marks, None

    def launch_memory(self, apk, cwd):
        """A warm launch held still for MEMORY_HOLD s past its first frame, past the instance's idle trim (Host.Memory,
        3 s still), then quit. Marks (MB): `standby footprint`, the ready standby's before it takes the launch (what the
        next one costs while it waits, beside the instance), `idle footprint`, the instance's, and `with standby`,
        their sum: what one app open costs on a Mac."""
        try:
            standby = footprint_mb(int(open(self.sock + ".pid").read().strip()))
        except (OSError, ValueError):
            standby = None
        if standby is None:
            return None, "no standby to measure"
        port = free_port()
        env = dict(self.env, APKSIM_T0=str(int(time.time() * 1000)))
        p = subprocess.Popen([self.launcher, "--headless", "--no-network", "--control", str(port), apk],
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, env=env, cwd=cwd)
        err, frame = [], threading.Event()

        def drain():
            # The whole launch: a full pipe would block the app's logging, and `quit` with it.
            for line in p.stderr:
                err.append(line)
                if MARK.match(line.rstrip("\n")) and "first-frame" in line:
                    frame.set()
            frame.set()

        reader = threading.Thread(target=drain, daemon=True)
        reader.start()
        fp = None
        try:
            if frame.wait(180) and p.poll() is None:
                time.sleep(MEMORY_HOLD)
                pid = subprocess.run(["lsof", "-nP", "-t", f"-iTCP:{port}", "-sTCP:LISTEN"], capture_output=True,
                                     text=True).stdout.split()
                fp = footprint_mb(int(pid[0])) if pid else None
                control(port, "quit")
                p.wait(20)
        except (OSError, subprocess.TimeoutExpired, ValueError):
            pass
        finally:
            if p.poll() is None:
                p.kill()
            p.wait()
            reader.join(5)
        text = "".join(err)
        marks = {name.strip(): int(ms) for name, ms in MARK.findall(text)}
        if "first-frame" not in marks or fp is None:
            return None, f"no footprint (exit {p.returncode})\n{text[-2000:]}"
        if "handoff" not in marks:
            return None, "launched cold: no standby took it\n" + text[-2000:]
        marks.update({"standby footprint": standby, "idle footprint": fp, "with standby": round(fp + standby, 1)})
        return marks, None


def footprint_mb(pid):
    """A process's physical footprint in MB (macOS `footprint`: dirty and compressed memory, what Activity Monitor and
    memory pressure count), or None."""
    out = subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", out)
    return None if not m else round(float(m[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m[2]], 1)


def control(port, cmd, timeout=10):
    with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
        s.sendall((cmd + "\n").encode())
        return s.makefile().readline().strip()


def memory_pressure():
    """macOS's memory pressure level (1 normal, 2 warning, 4 critical), 1 where unknown. Above normal, standbys quit
    and instances collect at once (docs/internals/launch.md "Rules"): kept beside each memory launch."""
    try:
        return int(subprocess.run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"], capture_output=True,
                                  text=True).stdout.strip() or 1)
    except (OSError, ValueError):
        return 1


PORTS, PORTS_LOCK = set(), threading.Lock()


def free_port():
    """A free port that no launch of this run was given before: two are launched at once."""
    with PORTS_LOCK:
        while True:
            with socket.socket() as s:
                s.bind(("127.0.0.1", 0))
                port = s.getsockname()[1]
            if port not in PORTS:
                PORTS.add(port)
                return port


def mann_whitney_greater(xs, ys):
    """One-sided p-value that values in ys tend to be greater than in xs (normal approximation, tie-corrected)."""
    n1, n2 = len(xs), len(ys)
    ranked = sorted([(v, 0) for v in xs] + [(v, 1) for v in ys])
    ranks, i, ties = [0.0] * len(ranked), 0, 0.0
    while i < len(ranked):
        j = i
        while j + 1 < len(ranked) and ranked[j + 1][0] == ranked[i][0]:
            j += 1
        for k in range(i, j + 1):
            ranks[k] = (i + j) / 2 + 1
        t = j - i + 1
        ties += t ** 3 - t
        i = j + 1
    u = sum(r for r, (_, side) in zip(ranks, ranked) if side == 1) - n2 * (n2 + 1) / 2
    n = n1 + n2
    var = n1 * n2 / 12 * ((n + 1) - ties / (n * (n - 1)))
    if var <= 0:
        return 1.0
    z = (u - n1 * n2 / 2 - 0.5) / math.sqrt(var)  # continuity correction
    return 0.5 * math.erfc(z / math.sqrt(2))


def iqr(vs):
    if len(vs) < 4:
        return 0
    q = statistics.quantiles(vs, n=4)
    return q[2] - q[0]


def budget(m):
    """(fraction, absolute slack) a metric may grow by: max_slower/slack_ms for times, max_larger/slack_mb for memory."""
    return m.get("max_slower", m.get("max_larger", 0)), m.get("slack_ms", m.get("slack_mb", 0))


def judge(metrics, samples, alpha):
    rows = []
    for name, m in metrics.items():
        base, head = samples["base"][m["mode"]].get(m["mark"], []), samples["head"][m["mode"]].get(m["mark"], [])
        if not base or not head:
            rows.append({"metric": name, "verdict": "missing"})
            continue
        mb, mh = statistics.median(base), statistics.median(head)
        frac, slack = budget(m)
        limit = mb * (1 + frac) + slack
        p = mann_whitney_greater(base, head)
        p_faster = mann_whitney_greater(head, base)
        gate = m.get("gate", True)
        if mh > limit and p < alpha:
            verdict = "over budget" if gate else ("larger" if m["mode"] == "memory" else "slower") + " (not gated)"
        elif mh > limit:
            verdict = "inconclusive"
        elif mh < mb * (1 - frac) and p_faster < alpha:
            verdict = "faster"
        else:
            verdict = "ok"
        rows.append({"metric": name, "gate": gate, "base_median": mb, "head_median": mh, "base_iqr": iqr(base),
                     "head_iqr": iqr(head), "change": mh / mb - 1 if mb else 0, "limit": limit, "p": p,
                     "n": (len(base), len(head)), "unit": m.get("unit", "ms"), "verdict": verdict})
    return rows


def within_budget(m, base, head, p):
    """Whether these launches already show that the head is within the metric's budget: its median is, and a one-sided
    Mann-Whitney test says its launches run below the anchor's own, each moved up to the limit (p-value below `p`)."""
    if not base or not head:
        return False
    frac, slack = budget(m)
    limits = [b * (1 + frac) + slack for b in base]
    return (statistics.median(head) <= statistics.median(base) * (1 + frac) + slack
            and mann_whitney_greater(head, limits) < p)


def accept_p(accept, i):
    """The p-value below which a metric is accepted after round `i`, or None: that of the last step reached."""
    return next((s["p"] for s in reversed(accept or []) if i >= s["from"]), None)


def rounds_until_decided(metrics, open_metrics, runs, accept, measure_round, samples, alpha, failures=()):
    """One batch: up to `runs` rounds of the kinds of launch (modes) that `open_metrics` still need, each metric's row
    judged when it is accepted (`within_budget`) or at the batch's end. measure_round(i, modes) adds one round's
    launches to `samples`. A metric that is not gated ends with the last gated one of its mode. Nothing is accepted
    early once `failures` (launches that failed, which leave no sample) has an entry."""
    rows, undecided = {}, list(open_metrics)
    row = lambda n: judge({n: metrics[n]}, samples, alpha)[0]
    for i in range(1, runs + 1):
        gated = [n for n in undecided if metrics[n].get("gate", True)]
        modes = sorted({metrics[n]["mode"] for n in gated or undecided})
        measure_round(i, modes)
        p = accept_p(accept, i)
        if p and not failures and i < runs:
            for n in gated:
                m = metrics[n]
                if within_budget(m, samples["base"][m["mode"]].get(m["mark"], []),
                                 samples["head"][m["mode"]].get(m["mark"], []), p):
                    rows[n] = row(n)
                    undecided.remove(n)
            if gated and not any(n in undecided for n in gated):
                break
    for n in undecided:
        rows[n] = row(n)
    return rows


def decide(history):
    """Final verdict of one metric from its rows, one per batch so far, and whether another batch is needed.
    Fails on two batches over budget; a batch over its limit (significant or not) without that asks for another."""
    if sum(r["verdict"] == "over budget" for r in history) >= 2:
        return "over budget", False
    last = history[-1]
    if last["verdict"] in ("over budget", "inconclusive"):
        return "inconclusive", True
    return last["verdict"], False


def self_test():
    """The decision rules on synthetic batches (no launches): `startup-gate.py --self-test`."""
    rnd = random.Random(7)
    metrics = {"warm": {"mode": "warm", "mark": "first-frame", "max_slower": 0.10, "slack_ms": 15}}

    def row(base_ms, head_ms, n=12):
        noise = lambda mu: [mu + rnd.randint(-6, 6) for _ in range(n)]
        return judge(metrics, {"base": {"warm": {"first-frame": noise(base_ms)}},
                               "head": {"warm": {"first-frame": noise(head_ms)}}}, 0.01)[0]

    cases = [
        ("same speed", [(200, 202)], ("ok", False)),
        ("within budget", [(200, 225)], ("ok", False)),
        ("over budget once: measure again", [(200, 280)], ("inconclusive", True)),
        ("over budget twice: fail", [(200, 280), (200, 280)], ("over budget", False)),
        # A slow first batch must not outweigh a fresh batch within budget (pooled, 240 against a 235 limit, would fail).
        ("slow batch, then a clean one", [(200, 280), (200, 200)], ("ok", False)),
        ("over, clean, over: one batch is not two in a row, but two in all", [(200, 280), (200, 200), (200, 280)],
         ("over budget", False)),
        ("much faster", [(200, 150)], ("faster", False)),
    ]
    bad = 0
    for name, batches, want in cases:
        got = decide([row(b, h) for b, h in batches])
        print(f"{'ok  ' if got == want else 'FAIL'} {name}: {got}")
        bad += got != want
    # A memory metric's budget is max_larger (a fraction) plus slack_mb.
    mem = {"idle": {"mode": "memory", "mark": "idle footprint", "unit": "MB", "max_larger": 0.05, "slack_mb": 2}}
    for name, base_mb, head_mb, want in (("memory within 5%", 200, 208, "ok"), ("memory 10% larger", 200, 220, "over budget")):
        got = judge(mem, {"base": {"memory": {"idle footprint": [base_mb + rnd.randint(-1, 1) for _ in range(8)]}},
                          "head": {"memory": {"idle footprint": [head_mb + rnd.randint(-1, 1) for _ in range(8)]}}},
                    0.05)[0]["verdict"]
        print(f"{'ok  ' if got == want else 'FAIL'} {name}: {got}")
        bad += got != want
    # Early acceptance: a head well within its budget ends its batch early, one kind of launch before the other; a head
    # clearly over budget is not accepted, so it gets every round of two batches, as without `accept`.
    both = {"warm": metrics["warm"], "cold": {"mode": "cold", "mark": "first-frame", "max_slower": 0.10, "slack_ms": 40}}
    steps = [{"from": 3, "p": 0.05}, {"from": 12, "p": 0.2}]
    for name, warm_ms, cold_ms, fails_at, want in (
            ("clearly within budget: both kinds end at the first look", 190, 700, 0,
             ({"warm": 3, "cold": 3}, ["ok", "faster"])),
            ("cold ends early, a slow warm gets every round", 280, 700, 0,
             ({"warm": 20, "cold": 3}, ["over budget", "faster"])),
            ("a little over the limit: every round", 238, 1143, 0, ({"warm": 20, "cold": 20}, None)),
            ("a little within it: not before the second step", 233, 700, 0, ({"warm": 12, "cold": 3}, ["ok", "faster"])),
            ("a launch that failed: every round (one warm launch without a time)", 190, 700, 3,
             ({"warm": 19, "cold": 20}, ["ok", "faster"]))):
        failed, samples = [], {side: {"warm": {}, "cold": {}} for side in ("base", "head")}
        speed = {"base": {"warm": 200, "cold": 1000}, "head": {"warm": warm_ms, "cold": cold_ms}}
        # A spread wide enough that the launches of the two sides overlap at the limit.
        jitter = (-12, 9, -6, 12, 0, 6, -9, 3)

        def one_round(i, modes):
            for k, side in enumerate(samples):
                for mode in modes:
                    if (i, side, mode) == (fails_at, "head", "warm"):
                        failed.append("head warm")
                        continue
                    samples[side][mode].setdefault("first-frame", []).append(speed[side][mode] + jitter[(i + 3 * k) % 8])

        got = rounds_until_decided(both, list(both), 20, steps, one_round, samples, 0.05, failed)
        rounds = {mode: len(samples["head"][mode]["first-frame"]) for mode in ("warm", "cold")}
        fine = rounds == want[0] and (want[1] is None or [got["warm"]["verdict"], got["cold"]["verdict"]] == want[1])
        print(f"{'ok  ' if fine else 'FAIL'} {name}: {rounds}, {got['warm']['verdict']}, {got['cold']['verdict']}")
        bad += not fine
    missing = judge({"x": {"mode": "warm", "mark": "appinfo", "max_slower": 0.1}},
                    {"base": {"warm": {}}, "head": {"warm": {}}}, 0.01)[0]["verdict"]
    print(f"{'ok  ' if missing == 'missing' else 'FAIL'} a mark no launch printed is missing: {missing}")
    bad += missing != "missing"
    sys.exit(1 if bad else 0)


def table(rows, base_name, head_name, better="faster"):
    out = [f"| metric | {base_name} | {head_name} | change | budget | p | launches | |",
           "|---|---:|---:|---:|---:|---:|---:|---|"]
    for r in rows:
        if r["verdict"] == "missing":
            out.append(f"| {r['metric']} | | | | | | | no samples |")
            continue
        icon = {"over budget": "❌ over budget", "faster": f"✅ {better}", "ok": "✅", "inconclusive": "⚠️ inconclusive"}.get(r["verdict"], r["verdict"])
        u = r.get("unit", "ms")
        out.append(f"| {r['metric']} | {r['base_median']:.0f} {u} ±{r['base_iqr'] / 2:.0f} | "
                   f"{r['head_median']:.0f} {u} ±{r['head_iqr'] / 2:.0f} | {r['change'] * 100:+.1f}% | "
                   f"≤ {r['limit']:.0f} {u} | {r['p']:.3f} | {r['n'][0]}+{r['n'][1]} | {icon} |")
    return "\n".join(out)


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base", required=True)
    ap.add_argument("--head", required=True)
    ap.add_argument("--base-home")
    ap.add_argument("--head-home")
    ap.add_argument("--apk", required=True)
    ap.add_argument("--config", default=os.path.join(ROOT, "scripts", "startup-gate.json"))
    ap.add_argument("--runs", type=int)
    ap.add_argument("--json")
    ap.add_argument("--summary", help="append the Markdown report here (GITHUB_STEP_SUMMARY)")
    ap.add_argument("--base-name")
    ap.add_argument("--head-name", default="this build")
    a = ap.parse_args()
    cfg = json.load(open(a.config))
    runs, alpha, metrics = a.runs or cfg["runs"], cfg.get("alpha", 0.01), cfg["metrics"]
    accept = cfg.get("accept")
    modes = sorted({m["mode"] for m in metrics.values()})
    apk = os.path.abspath(a.apk)
    sides = {"base": Install("base", a.base, a.base_home), "head": Install("head", a.head, a.head_home)}
    base_name = a.base_name or cfg.get("anchor", "anchor")
    cwd = tempfile.mkdtemp(prefix="startup-gate-")
    batches = []  # per batch: side -> mode -> mark -> launches (ms)
    failures, deaths = [], []

    # Whether the two sides can launch at once (a build against itself has one standby for both).
    apart = len({s.sock for s in sides.values()}) == len(sides)

    def ready_all():
        # A warm launch is followed by the next standby booting (seconds of CPU): no launch starts while any standby of
        # either install is still booting (those of measure_together's two launches boot together).
        if "warm" in modes or "memory" in modes:
            for s in sides.values():
                if not s.standby_ready(deaths):
                    print(f"startup-gate: {s.name}'s standby did not come up (log: {s.sock}.log)", file=sys.stderr)
                    print("\n".join(deaths), file=sys.stderr)
                    sys.exit(2)
        # Then the machine itself quiet (the last instance exiting, the OS's own work), up to a few seconds: on a
        # 3-core runner one busy process is a third of it. What was idle goes into the launch's record.
        end = time.time() + 5
        idle = cpu_idle()
        while idle < 80 and time.time() < end:
            idle = cpu_idle()
        return idle

    def measure(side, mode, record=True):
        idle = ready_all()
        note(side, mode, idle, record, *sides[side].launch(apk, mode, cwd))

    def measure_together(mode, record=True):
        # Both sides at once: for launches whose time does not count.
        if not apart:
            for side in sides:
                measure(side, mode, record)
            return
        idle = ready_all()
        with concurrent.futures.ThreadPoolExecutor(len(sides)) as pool:
            done = list(pool.map(lambda s: s.launch(apk, mode, cwd), sides.values()))
        for side, result in zip(sides, done):
            note(side, mode, idle, record, *result)

    def stop_all():
        with concurrent.futures.ThreadPoolExecutor(len(sides)) as pool:
            list(pool.map(Install.stop_standbys, sides.values() if apart else [sides["base"]]))

    def note(side, mode, idle, record, marks, err):
        if marks is None:
            failures.append(f"{side} {mode}: {err}")
            print(f"  {side:4} {mode}: FAILED {err.splitlines()[0]}", flush=True)
            if len(failures) > max(3, runs // 2):
                for f in failures:
                    print(f, file=sys.stderr)
                sys.exit(2)
            return
        extra = (f", standby {marks['standby footprint']:.0f} MB, idle {marks['idle footprint']:.0f} MB"
                 if mode == "memory" else "")
        print(f"  {side:4} {mode}: first frame {marks['first-frame']:5d} ms{extra} (cpu {idle}% idle before)", flush=True)
        marks["cpu-idle-before"] = idle
        if mode == "memory":
            marks["memory-pressure"] = memory_pressure()
        if record:
            for k, v in marks.items():
                batches[-1][side][mode].setdefault(k, []).append(v)

    stop_all()
    # The first launches of an APK translate its classes and fill the class cache. Not measured, so both sides at once.
    # Over 64 earlier runs a second launch of each kind was already as fast as the job's median. A memory launch is held
    # still here too: what runs after the first frame fills the cache as well, and without it round 1's instances were a
    # quarter larger than every later round's.
    print("warming up", flush=True)
    for mode in modes:
        measure_together(mode, record=False)

    def one_round(i, modes):
        print(f"round {i} of batch {len(batches)}", flush=True)
        if "memory" in modes:
            # Most of a memory launch is holding still, and a footprint, unlike a time, does not grow because another
            # instance is idle beside it. Each pair sees the same memory pressure.
            measure_together("memory")
        plan = [(side, mode) for side in sides for mode in modes if mode != "memory"]
        random.shuffle(plan)
        for side, mode in plan:
            measure(side, mode)

    # Each batch is judged on its own launches (pooling would let one slow stretch outweigh a fresh batch that is
    # within budget). A batch over budget is followed by another, of the metrics it left open; two over budget fail.
    history = {name: [] for name in metrics}
    pending = list(metrics)
    while True:
        batches.append({side: {m: {} for m in modes} for side in sides})
        rows = rounds_until_decided(metrics, pending, runs, accept, one_round, batches[-1], alpha, failures)
        missing = [n for n, r in rows.items() if r["verdict"] == "missing" and metrics[n].get("gate", True)]
        if missing:
            print(f"startup-gate: no samples for gated metric(s) {', '.join(missing)}: no launch printed their mark "
                  f"(a mark from -Dapksim.timing=verbose needs that switch)", file=sys.stderr)
            stop_all()
            sys.exit(2)
        for n, r in rows.items():
            history[n].append(r)
        over_limit = [n for n in rows if metrics[n].get("gate", True) and decide(history[n])[1]]
        if not over_limit or len(batches) == 3:
            break
        print(f"{', '.join(over_limit)} over budget in batch {len(batches)}: measuring a batch of {runs} more rounds "
              f"before it counts", flush=True)
        print(table(list(rows.values()), base_name, a.head_name), flush=True)
        # With them, what is only reported of the same kinds of launch.
        kinds = {metrics[n]["mode"] for n in over_limit}
        pending = [n for n in metrics if n in over_limit or (metrics[n]["mode"] in kinds and not metrics[n].get("gate", True))]
    stop_all()
    # Each metric's numbers in the last batch that measured it, with its verdict over all its batches.
    rows = [history[n][-1] for n in metrics]
    for r in rows:
        if r.get("gate", True):
            r["verdict"] = decide(history[r["metric"]])[0]
    per_batch = ["", "| batch | " + " | ".join(metrics) + " |", "|---|" + "---:|" * len(metrics)]
    for i in range(len(batches)):
        per_batch.append(f"| {i + 1} | " + " | ".join(
            ("" if i >= len(history[n]) else f"{history[n][i]['change'] * 100:+.1f}% (p {history[n][i]['p']:.3f})"
             if "change" in history[n][i] else "no samples") for n in metrics) + " |")

    over = [r for r in rows if r["verdict"] == "over budget"]
    config = os.path.relpath(a.config, ROOT) if a.config.startswith(ROOT) else a.config
    memory = modes == ["memory"]
    what = (f"warm launches each of `{os.path.basename(apk)}` (headless, `--no-network`), held still {MEMORY_HOLD} s past "
            "the first frame (the instance trims its heap after 3 s still), then the physical footprint (`footprint "
            "PID`) of the instance and of the standby that waited before it" if memory else
            f"launches each of `{os.path.basename(apk)}` (headless, `--no-network`), from the launcher's start to the "
            "app's first frame")
    pressure = [v for side in batches[-1].values() for v in side.get("memory", {}).get("memory-pressure", [])]
    steps = ", ".join("p < {p} from round {from}".format(**s) for s in accept or [])
    early = (f" A kind of launch stops before its {runs} rounds once its launches show it within budget "
             f"({steps})." if accept else "")
    report = [f"### {'Memory' if memory else 'Startup time'}: {a.head_name} against {base_name}", "",
              table(rows, base_name, a.head_name, "smaller" if memory else "faster"),
              *(per_batch if len(batches) > 1 else []), "",
              f"Medians of the last batch's up to {runs} {what}; ± is half the interquartile range.{early} Over budget means "
              f"{'larger' if memory else 'slower'} than the budget **and** p < {alpha} (one-sided Mann-Whitney) in two "
              f"batches of {runs} rounds, each judged on its own. Load average at the end: "
              f"{' '.join(f'{x:.1f}' for x in os.getloadavg())}."
              + (f" Memory pressure above normal during {sum(v > 1 for v in pressure)} of {len(pressure)} launches."
                 if pressure else "")]
    if over and memory:
        report += ["", "**The idle footprint grew past its budget.** Compare `scripts/bench.py --mem` runs and "
                   "`footprint -v PID` / `vmmap --summary PID` of an idle instance (docs/startup-gate.md, \"Memory\"); "
                   f"if the cost is wanted, raise the budget in `{config}` in the same pull request and say why."]
    elif over:
        report += ["", "**Startup got slower than its budget.** Find the cause with `-Dapksim.timing=verbose` and "
                   "`scripts/bench.py` (docs/startup-gate.md); if the cost is wanted, raise the budget in "
                   f"`{config}` in the same pull request and say why."]
    elif any(r["verdict"] == "inconclusive" for r in rows):
        report += ["", "⚠️ A median is over budget, but the launches were too spread out to tell it from noise (a busy "
                   "machine). Not failed; run the job again to check."]
    elif any(r["verdict"] == "faster" for r in rows):
        report += ["", f"{'Smaller' if memory else 'Faster'} than the anchor by more than the budget: once this is on "
                   f"main, a release with it can become the new anchor (`{config}`), so the gain is kept."]
    if deaths:
        report += ["", f"⚠️ {len(deaths)} standby JVM(s) died while booting and were started again (a crash, not a "
                   "startup time; the log tail is in the JSON report)."]
    if failures:
        report += ["", f"{len(failures)} launch(es) failed and were left out:", "```",
                   *(f.splitlines()[0] for f in failures), "```"]
    text = "\n".join(report)
    print(text)
    if a.summary:
        with open(a.summary, "a") as f:
            f.write(text + "\n")
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"anchor": base_name, "apk": os.path.basename(apk), "rows": rows, "batches": batches,
                       "failures": failures, "standby_deaths": deaths,
                       "loadavg": os.getloadavg()}, f, indent=1)
    sys.exit(1 if over else 0)


if __name__ == "__main__":
    main()
