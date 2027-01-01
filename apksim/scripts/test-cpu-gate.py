#!/usr/bin/env python3
"""Test-run CPU gate: the CPU-seconds a fixed slice of the test app's suite costs with this build, against an anchor
release, in three shapes: one process, isolated processes, and a first run on an empty class cache
(docs/test-cpu-gate.md).

Usage: test-cpu-gate.py --base WHERE --head WHERE APP.apk TEST.apk [--pairs N] [--shape NAME]... [--config FILE]
                        [--base-home DIR] [--head-home DIR] [--base-name NAME] [--head-name NAME] [--json OUT]
                        [--summary FILE] [--advisory] [--head-burn SEC]
                        [--figure cpu|instructions] [--timeout SEC] [--minutes N]
       test-cpu-gate.py --self-test   (the rules on made-up figures, and whole runs against stand-in installs)

WHERE is an apksim folder (a checkout or an unpacked release, its startup cache trained; --*-home is its state folder
if it has one of its own) or image:NAME, a Linux image in the local container engine. Both run the same two APKs, each
with its own instrument.py and only with options the anchor has too. A run's figure is user + system seconds of
instrument.py and every process it waited for, read in the container for an image. On a Mac that counts them (not in a
virtual machine) it is the instructions the tests' processes retired, which other work hardly moves.

The two builds take turns on one machine, in pairs whose order is shuffled, and only the ratio within a pair counts. A
batch of pairs is over budget when the median of its ratios is over 1 + max_more; a shape that is gets a second batch, and
a third if the two disagree, each judged on its own, and fails when two are over. --head-burn makes each of the head's
processes spin for SEC CPU-seconds before it starts: a regression made on purpose, to see it caught. After --minutes no
further pair starts, and a shape that still needed one says so.

Exit status: 0 within budget, 1 over budget, 2 a shape could not be judged (runs failed, the two did not run the same
tests, no time left). With --advisory always 0: what would have failed is in the report and a warning annotation on the job."""
import argparse, ctypes, json, os, random, re, shlex, shutil, signal, statistics, subprocess, sys, tempfile, time
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGE = "dev.apksim.composeapp."
TIMEOUT = 180  # seconds (--timeout): a run of a slice takes a few; one that takes this long hangs
INSTRUCTIONS = 31  # in 64-bit words, of rusage_info_v4 (sys/resource.h)
# The self-test's runs vary by this share of their figure, so a pair's ratio by 1.4 times it: what a loaded Mac gave (docs/test-cpu-gate.md).
SPREAD = 0.06
KEPT = ("framework",)  # the state folder's cache/ as an install has it before its first run: the Linux image ships this


def instructions(pid):
    """Instructions a process has retired, a Mac's own count, of one that has ended but is not reaped too (in thousands
    of millions); 0 where the kernel counts none: in a virtual machine, which GitHub's macos-15 is."""
    info = (ctypes.c_uint64 * 64)()  # rusage_info_v4: a 16-byte uuid, then 64-bit counters
    if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pid_rusage(pid, 4, ctypes.byref(info)) != 0:
        return 0
    return info[INSTRUCTIONS] / 1e9


def counted(folder, cmd):
    """Runs a process of the tests, leaves its instructions in a file of [folder], and ends as it did. On a Mac only:
    nothing else there adds up the instructions of processes that instrument.py starts and reaps."""
    p = subprocess.Popen(cmd)
    # Its end awaited without reaping it (P_PID, WEXITED | WNOWAIT): os.waitid is not there on a Mac before Python 3.13.
    ctypes.CDLL(None).waitid(1, p.pid, (ctypes.c_char * 256)(), 0x04 | 0x20)
    with open(os.path.join(folder, str(p.pid)), "w") as f:
        f.write(str(instructions(p.pid)))
    code = p.wait()
    if code < 0:
        signal.signal(-code, signal.SIG_DFL)
        os.kill(os.getpid(), -code)
    return code


def end_tree(p):
    """Kills a process and everything below it, parents first. Not by process group: instrument.py gives each test process
    one of its own."""
    below = {}
    for line in subprocess.run(["ps", "-Ao", "pid=,ppid="], stdout=subprocess.PIPE, text=True).stdout.splitlines():
        pid, parent = map(int, line.split())
        below.setdefault(parent, []).append(pid)
    tree = [p.pid]
    for pid in tree:  # (grows as it goes)
        tree += below.get(pid, [])
    for pid in tree:
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:  # (a process that left the tree before the look may still hold the pipes: not waited for)
        p.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        pass


def measure(empty, xml, cmd):
    """Runs one slice and prints its figures as JSON: the half of the gate that runs in the container, where the time
    of the tests' processes can be read."""
    import resource
    cache = os.path.join(os.environ["APKSIM_HOME"], "cache")
    aside = cache + ".filled"

    def move(src, dst):
        os.makedirs(dst, exist_ok=True)
        for name in os.listdir(src):
            if name not in KEPT:
                shutil.move(os.path.join(src, name), dst)

    def clear():
        for name in os.listdir(cache):
            if name not in KEPT:
                p = os.path.join(cache, name)
                shutil.rmtree(p) if os.path.isdir(p) else os.remove(p)

    if os.path.exists(aside):  # a first run that was killed left its own cache in the place of the filled one
        clear()
        move(aside, cache)
        os.rmdir(aside)
    if empty:  # the other shapes' caches stand aside: what this one leaves would not do for them
        move(cache, aside)
    if os.path.exists(xml):
        os.remove(xml)
    counts = os.path.join(os.path.dirname(xml), "counts")
    shutil.rmtree(counts, ignore_errors=True)
    os.makedirs(counts)
    t = time.time()
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    u = resource.getrusage(resource.RUSAGE_CHILDREN)
    if empty:
        clear()
        move(aside, cache)
        os.rmdir(aside)
    each = [float(open(os.path.join(counts, n)).read() or 0) for n in os.listdir(counts)]
    tests = {}
    if os.path.exists(xml):
        for c in ET.parse(xml).iter("testcase"):
            how = next((k for k in ("failure", "error", "skipped") if c.find(k) is not None), "passed")
            tests[f"{c.get('classname')}#{c.get('name')}"] = how
    print("\n" + json.dumps({"cpu": round(u.ru_utime + u.ru_stime, 3), "wall": round(time.time() - t, 2), "instructions": round(sum(each), 3) if each and all(each) else None,
                             "status": r.returncode, "tests": tests, "tail": r.stdout[-1500:] if r.returncode else ""}))


class Arm:
    """One build: a folder, run here with a state folder made for the gate, or an image, in a container kept for it."""

    def __init__(self, name, where, home, work, burn=0, timeout=TIMEOUT):
        self.name, self.burn, self.timeout, self.container = name, burn, timeout, None
        self.dir = os.path.join(work, name)
        os.makedirs(self.dir)
        if where.startswith("image:"):
            # --init: something must reap what a test leaves running when PID 1 is a sleep.
            r = subprocess.run(["docker", "run", "-d", "--rm", "--init", "-v", f"{work}:/work", "-v",
                                f"{os.path.abspath(__file__)}:/gate.py:ro", "--entrypoint", "sleep", where[len("image:"):],
                                "7200"], stdout=subprocess.PIPE, text=True, check=True)
            self.container = r.stdout.strip()
            self.prefix = ["docker", "exec", self.container, "python3", "/gate.py"]
            self.gate, self.apksim = "python3 /gate.py", "/opt/apksim/apksim"
            self.counts = False
            self.work, self.instrument, self.env = "/work", ["instrument.py"], None
            return
        folder = os.path.abspath(where)
        home = os.path.abspath(home) if home else os.path.join(folder, "work")
        state = os.path.join(self.dir, "state")
        os.makedirs(os.path.join(state, "cache"))
        for f in ("app.aot", "app.aot.root", "app.aot.release"):
            if os.path.exists(os.path.join(home, f)):
                shutil.copy2(os.path.join(home, f), state)  # (copy2: a cache older than the jar is not used)
        if not os.path.exists(os.path.join(state, "app.aot")):
            raise OSError(f"{home} has no startup cache (apksim --train --headless)")
        for f in KEPT:
            if os.path.isdir(os.path.join(home, "cache", f)):
                shutil.copytree(os.path.join(home, "cache", f), os.path.join(state, "cache", f))
        self.prefix = [sys.executable, os.path.abspath(__file__)]
        self.counts = sys.platform == "darwin"
        self.gate, self.apksim = shlex.join(self.prefix), shlex.quote(os.path.join(folder, "apksim"))
        self.work, self.instrument = work, [sys.executable, os.path.join(folder, "scripts", "instrument.py")]
        self.env = dict(os.environ, APKSIM_HOME=state, APKSIM_STANDBY="0")
        for k in ("APKSIM_JOBS", "APKSIM_JOBS_DIR"):
            self.env.pop(k, None)

    def run(self, shape):
        """One slice's figures, with "error" when they count for nothing."""
        xml = f"{self.work}/{self.name}/junit.xml"
        wrap = ([f"--count {shlex.quote(f'{self.work}/{self.name}/counts')}"] if self.counts else []) + ([f"--burn {self.burn}"] if self.burn else [])
        cmd = [*self.prefix, "--measure", shape["cache"], xml, *self.instrument, f"{self.work}/app.apk", f"{self.work}/test.apk",
               "--xml", xml, *shape.get("options", []), "-e", "class", ",".join(PACKAGE + c for c in shape["classes"]),
               *(["--apksim", " ".join([self.gate, *wrap, self.apksim])] if wrap else [])]
        p = subprocess.Popen(cmd, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace")
        try:
            stdout, stderr = p.communicate(timeout=self.timeout)
        except subprocess.TimeoutExpired:
            end_tree(p)
            if self.container:  # what `docker exec` started lives on without it: all of it but the init, killed in there
                subprocess.run(["docker", "exec", self.container, "sh", "-c", "kill -9 -1"], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, timeout=60)
            return {"error": f"no end after {self.timeout:g} s"}
        try:
            out = json.loads(stdout.splitlines()[-1])
        except (ValueError, IndexError):
            return {"error": f"no figures (exit {p.returncode}): {(stderr or stdout)[-1500:]}"}
        failed = sorted(t for t, how in out["tests"].items() if how in ("failure", "error"))
        if failed or out["status"] or "passed" not in out["tests"].values():
            out["error"] = (f"exit {out['status']}, {len(out['tests'])} tests" + (f", failed: {', '.join(failed[:5])}" if failed else "")
                            + "\n" + out["tail"])
        return out

    def close(self):
        if self.container:
            subprocess.run(["docker", "rm", "-f", self.container], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def judge(pairs, max_more):
    """One batch of (anchor, head) figures: the median of the pairs' ratios, how many pairs cost more, over budget or not.
    Of the rules tried on measured runs it fails the same build least for what it catches (docs/test-cpu-gate.md)."""
    ratios = [h / b for b, h in pairs]
    ratio = statistics.median(ratios)
    return {"ratio": ratio, "more": sum(r > 1 for r in ratios), "pairs": len(ratios), "over": ratio > 1 + max_more}


def verdict(batches, max_more):
    """("ok" | "over" | "unsure" | "less", whether to measure another batch) from a shape's batches so far: within budget
    at first is done; over it, two of at most three batches decide."""
    rows = [judge(b, max_more) for b in batches]
    over = sum(r["over"] for r in rows)
    if over == 2:
        return "over", False
    if over and len(rows) < 3:
        return "unsure", True
    less = rows[-1]["ratio"] < 1 - max_more and not rows[-1]["more"]  # one batch says it, so every pair must
    return "unsure" if over else "less" if less else "ok", False


def gate(arms, shapes, pairs, max_more, figure=None, minutes=None, rnd=random):
    """Measures every shape: {shape: {"batches": [[(anchor, head)]], "runs": [...], "figure": ..., "verdict": ...}}."""
    until = time.monotonic() + minutes * 60 if minutes else float("inf")
    out = {n: {"batches": [], "runs": [], "failed": [], "figure": figure or "cpu"} for n in shapes}

    def take(name, side, tests=None):
        r = arms[side].run(shapes[name])
        if tests and "error" not in r and r["tests"] != tests:
            differ = sorted(t for t in {**tests, **r["tests"]} if tests.get(t) != r["tests"].get(t))
            r["error"] = "other results than in its first run: " + ", ".join(f"{t} {r['tests'].get(t, 'not run')}" for t in differ[:5])
        o = out[name]
        o["runs"].append({"side": side, "load": round(os.getloadavg()[0], 1), **{k: r[k] for k in ("cpu", "instructions", "wall", "error") if k in r}})
        print(f"  {name:12} {side:4} " + (f"{r['cpu']:6.2f} CPU-s {r['wall']:5.1f} s" + (f" {r['instructions']:6.1f} G instructions" if r["instructions"] else "") if "error" not in r else "FAILED " + r["error"]), flush=True)
        return r

    seen = {}
    for name in shapes:  # what fills the caches, and shows whether both builds can run the slice
        firsts = {}
        if time.monotonic() > until:
            out[name]["verdict"] = "out of time"
            continue
        for side in arms:
            # A shape on an empty cache needs no filling, but the first run after a build reads its files from the disk.
            for _ in range(2):
                if time.monotonic() > until:
                    break
                r = take(name, side)
                if "error" not in r:
                    firsts[side] = r
                    break
            out[name]["runs"][-1]["warm-up"] = True
        if len(firsts) < 2:
            out[name]["verdict"] = "out of time" if time.monotonic() > until else "failed"
            continue
        if not figure and all(r["instructions"] for r in firsts.values()):
            out[name]["figure"] = "instructions"
        firsts = seen[name] = {side: r["tests"] for side, r in firsts.items()}
        if firsts["base"] != firsts["head"]:
            differ = sorted(t for t in set(firsts["base"]) | set(firsts["head"]) if firsts["base"].get(t) != firsts["head"].get(t))
            out[name]["verdict"] = "different tests"
            out[name]["failed"] = [f"{t}: {firsts['base'].get(t, 'not run')} and {firsts['head'].get(t, 'not run')}" for t in differ]
    todo = [n for n in shapes if "verdict" not in out[n]]
    while todo:
        for n in todo:
            out[n]["batches"].append([])
        for i in range(pairs + 2):  # two spare rounds for pairs a failed run spoilt
            plan = [n for n in todo if len(out[n]["batches"][-1]) < pairs] if time.monotonic() < until else []
            rnd.shuffle(plan)
            if plan:
                print(f"pair {i + 1}", flush=True)
            for name in plan:
                order = ["base", "head"]
                rnd.shuffle(order)
                got = {side: take(name, side, seen[name][side]) for side in order}
                figures = [got[side].get(out[name]["figure"]) for side in ("base", "head")]
                if all(figures) and not any("error" in r for r in got.values()):
                    out[name]["batches"][-1].append(tuple(figures))
        for n in list(todo):
            if len(out[n]["batches"][-1]) < max(2, pairs - 1):
                late, more = time.monotonic() >= until, False
                out[n]["verdict"] = "out of time" if late else "failed"
                if late and len(out[n]["batches"]) > 1:
                    out[n]["batches"].pop()  # (too few pairs to judge)
            else:
                out[n]["verdict"], more = verdict(out[n]["batches"], max_more)
            if not more:
                todo.remove(n)
    return out


UNITS = {"cpu": "CPU-s", "instructions": "G instructions"}
WORDS = {"over": "❌ over budget", "unsure": "⚠️ over once of three", "ok": "✅", "less": "✅ cheaper",
         "failed": "⚠️ runs failed", "different tests": "⚠️ not the same tests", "out of time": "⚠️ no time left to judge it"}
UNJUDGED = ("failed", "different tests", "out of time")


def report(res, base, head, max_more):
    out = [f"### CPU of a test run: {head} against {base}", "",
           f"| shape | {base} | {head} | change | budget | pairs that cost more | |", "|---|---:|---:|---:|---:|---:|---|"]
    for name, r in res.items():
        if not r["batches"] or not r["batches"][-1]:
            out.append(f"| {name} | | | | | | {WORDS[r['verdict']]} |")
            continue
        for i, b in enumerate(r["batches"]):
            j, unit = judge(b, max_more), UNITS[r["figure"]]
            mid = [statistics.median(x) for x in zip(*b)]
            out.append(f"| {name}{', again' if i else ''} | {mid[0]:.1f} {unit} | {mid[1]:.1f} {unit} | {(j['ratio'] - 1) * 100:+.1f}% | "
                       f"≤ {max_more * 100:+.0f}% | {j['more']} of {j['pairs']} | {WORDS[r['verdict']] if i == len(r['batches']) - 1 else 'measured again'} |")
    out += ["", "User + system seconds (or, on a Mac that counts them, instructions retired) of the same tests from the same APKs with both builds, in turns on this machine; the change is the "
            "median of the pairs' ratios. A shape fails when two batches of pairs, each on its own, are over budget (docs/test-cpu-gate.md)."]
    if any(r["verdict"] == "over" for r in res.values()):
        out += ["", "**A test run costs more CPU than its budget allows.** docs/test-cpu-gate.md says how to find the cause; if the "
                "cost is wanted, raise `max_more` in `scripts/test-cpu-gate.json` in the same pull request and say why."]
    for name, r in res.items():
        bad = r["failed"] + [f"{x['side']}: {x['error'].splitlines()[0]}" for x in r["runs"] if "error" in x]
        if bad:
            out += ["", f"{name}: {len(bad)} run(s) or test(s) left out:", "```", *bad[:20], "```"]
    return "\n".join(out)


def status(res):
    said = {r["verdict"] for r in res.values()}
    return 1 if "over" in said else 2 if not said or said & set(UNJUDGED) else 0


def main():
    if sys.argv[1:2] == ["--measure"]:
        return measure(sys.argv[2] == "empty", sys.argv[3], sys.argv[4:])
    if sys.argv[1:2] == ["--count"]:
        burn = [sys.executable, __file__] if sys.argv[3] == "--burn" else []
        return counted(sys.argv[2], burn + sys.argv[3:])
    if sys.argv[1:2] == ["--burn"]:
        while time.process_time() < float(sys.argv[2]):
            pass
        os.execv(sys.argv[3], sys.argv[3:])
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("app")
    ap.add_argument("test")
    for side in ("base", "head"):
        ap.add_argument(f"--{side}", required=True)
        ap.add_argument(f"--{side}-home")
    ap.add_argument("--base-name")
    ap.add_argument("--head-name", default="this build")
    ap.add_argument("--config", default=os.path.join(ROOT, "scripts", "test-cpu-gate.json"))
    ap.add_argument("--pairs", type=int)
    ap.add_argument("--shape", action="append")
    ap.add_argument("--figure", choices=list(UNITS), help="what to judge (default: instructions where a Mac counts them)")
    ap.add_argument("--timeout", type=float, default=TIMEOUT, help="seconds after which a run hangs and is killed")
    ap.add_argument("--minutes", type=float, help="start no further pair after this long")
    ap.add_argument("--head-burn", type=float, default=0)
    ap.add_argument("--json")
    ap.add_argument("--summary", help="append the Markdown report here (GITHUB_STEP_SUMMARY)")
    ap.add_argument("--advisory", action="store_true")
    a = ap.parse_args()
    if a.pairs is not None and a.pairs < 2:
        ap.error("--pairs N: 2 or more (a batch is judged on at least two pairs)")
    with open(a.config) as f:
        cfg = json.load(f)
    unknown = sorted(set(a.shape or ()) - set(cfg["shapes"]))
    if unknown:
        ap.error(f"no shape {', '.join(map(repr, unknown))}: {a.config} has {', '.join(map(repr, cfg['shapes']))}")
    shapes = {n: s for n, s in cfg["shapes"].items() if not a.shape or n in a.shape}
    # (For image: the container engine must be able to mount it: with Colima, TMPDIR under the home folder.)
    work = os.path.realpath(tempfile.mkdtemp(prefix="test-cpu-gate-", dir=os.environ.get("RUNNER_TEMP")))
    arms, res, broken = {}, {}, None
    try:
        shutil.copyfile(a.app, os.path.join(work, "app.apk"))
        shutil.copyfile(a.test, os.path.join(work, "test.apk"))
        arms["base"] = Arm("base", a.base, a.base_home, work, timeout=a.timeout)
        arms["head"] = Arm("head", a.head, a.head_home, work, a.head_burn, a.timeout)
        res = gate(arms, shapes, a.pairs or cfg["pairs"], cfg["max_more"], a.figure, a.minutes)
    except (OSError, subprocess.CalledProcessError) as e:
        broken = str(e)
    finally:
        for arm in arms.values():
            arm.close()
        shutil.rmtree(work, ignore_errors=True)  # (a container's files are root's: the runner throws them away)
    text = (f"### CPU of a test run\n\nNot measured: {broken}" if broken else
            report(res, a.base_name or cfg["anchor"], a.head_name, cfg["max_more"]))
    print(text)
    if a.summary:
        with open(a.summary, "a") as f:
            f.write(text + "\n")
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"anchor": a.base_name or cfg["anchor"], "head": a.head_name, "max_more": cfg["max_more"], "shapes": res}, f, indent=1)
    code = 2 if broken else status(res)
    if code and a.advisory:
        what = "; ".join(f"{n}: {r['verdict']}" for n, r in res.items() if r["verdict"] in ("over", *UNJUDGED)) or broken
        print(f"::warning title=CPU of a test run::{a.head_name} against {a.base_name or cfg['anchor']}: {what}. Not a failure yet: see the job's summary and docs/test-cpu-gate.md")
        return 0
    return code


STANDIN = """#!/usr/bin/env python3
# A stand-in for instrument.py: spins for this build's cost and reports the tests it was asked for.
import os, shlex, subprocess, sys, time
cost, skip = float(os.environ["{side}_COST"]), os.environ.get("{side}_SKIPS", "")
here, nth = os.path.dirname(os.path.abspath(__file__)), os.environ.get("{side}_NTH")  # what the nth first run does: hang, or skip its test
while time.process_time() < cost: pass
if "--apksim" in sys.argv: subprocess.run(shlex.split(sys.argv[sys.argv.index("--apksim") + 1]), check=True)
classes = sys.argv[sys.argv.index("class") + 1].split(",")
cases = "".join(f'<testcase classname="{{c}}" name="t">' + ("<skipped/>" if c.endswith(skip or "!") else "") + "</testcase>" for c in classes)
open(sys.argv[sys.argv.index("--xml") + 1], "w").write(f"<testsuites>{{cases}}</testsuites>")
state = os.environ["APKSIM_HOME"]
first, before, filled = classes[0].endswith("First"), os.path.exists(state + "/warm"), os.path.exists(state + "/cache/classes")
assert os.path.exists(state + "/cache/framework") and filled == (before and not first), "not the cache this shape asks for"
os.makedirs(state + "/cache/classes", exist_ok=True)
if not first: open(state + "/warm", "w").close()
if first and nth:
    with open(here + "/firsts", "a+") as f:
        f.write("x")
        f.flush()
        n = f.tell()
    if n == int(nth.split()[0]) and nth.split()[1] == "hang":
        child = subprocess.Popen(["sleep", "77"], start_new_session=True)
        with open(here + "/hung", "w") as f: f.write(f"{{os.getpid()}} {{child.pid}}")
        child.wait()
    elif n == int(nth.split()[0]):
        open(sys.argv[sys.argv.index("--xml") + 1], "w").write(f"<testsuites>{{cases.replace('></testcase>', '><skipped/></testcase>', 1)}}<testcase classname='x' name='t'/></testsuites>")
sys.exit(int(os.environ.get("{side}_STATUS", 0)))
"""

DOCKER = """#!/usr/bin/env python3
# A stand-in container engine: an image is a folder, and what runs in its container runs here.
import os, signal, sys
a, here = sys.argv[1:], os.path.dirname(os.path.abspath(__file__))
if a[0] == "run":
    if a[-2].startswith("gone-"): sys.exit("no such image")
    image, mounts = a[-2], [a[i + 1] for i, x in enumerate(a) if x == "-v"]
    open(os.path.join(here, image), "w").write("\\n".join(m.split(":")[0] for m in mounts))
    print(image)
elif a[0] == "exec" and a[2:] == ["sh", "-c", "kill -9 -1"]:  # everything in the container but its init
    for pid in open(os.path.join(here, "installs", a[1], "scripts", "hung")).read().split():
        os.kill(int(pid), signal.SIGKILL)
elif a[0] == "exec":
    work, gate = open(os.path.join(here, a[1])).read().split("\\n")
    image = os.path.join(here, "installs", a[1])
    cmd = [w.replace("/work", work).replace("/opt/apksim", image).replace("/gate.py", gate) if w != "instrument.py" else image + "/scripts/instrument.py" for w in a[2:]]
    os.environ["APKSIM_HOME"] = image + "/work"
    os.execvp(cmd[0], cmd)
else:
    os.remove(os.path.join(here, a[-1]))
"""


def self_test():
    """What the rules make of made-up figures, then the whole script on stand-in builds, as folders and as images."""
    bad = []

    def check(name, ok, got=""):
        print(f"{'ok  ' if ok else 'FAIL'} {name}{'' if ok else f': {got}'}")
        bad.extend([] if ok else [name])

    rnd = random.Random(7)
    over, level, less = [(5.0, 6.0)] * 6, [(5.0, 5.1)] * 6, [(5.0, 4.0)] * 6
    for name, batches, want in (("within budget", [level], ("ok", False)), ("cheaper", [less], ("less", False)),
                                ("cheaper, but not in every pair", [less[1:] + [(5.0, 5.1)]], ("ok", False)),
                                ("over once: measured again", [over], ("unsure", True)),
                                ("over twice", [over, over], ("over", False)),
                                ("over, then not: a third decides", [over, level], ("unsure", True)),
                                ("over, not, over", [over, level, over], ("over", False)),
                                ("over once of three", [over, level, level], ("unsure", False)),
                                ("two slow runs", [[(5.0, 9.0)] * 2 + level[2:]], ("ok", False))):
        got = verdict(batches, 0.08)
        check(name, got == want, got)

    def failing(change, spread, runs=2000, pairs=6, max_more=0.08):
        n = 0
        for _ in range(runs):
            batches = []
            while True:
                batches.append([(rnd.gauss(5, 5 * spread), rnd.gauss(5 * change, 5 * change * spread)) for _ in range(pairs)])
                v, more = verdict(batches, max_more)
                if not more:
                    break
            n += v == "over"
        return n / runs
    same, worse = failing(1, SPREAD), failing(1.15, SPREAD)
    check(f"the same build fails 1 in 200 times at most ({same:.2%})", same <= 0.005, same)
    check(f"+15% is caught 9 in 10 times at least ({worse:.1%})", worse >= 0.90, worse)

    with tempfile.TemporaryDirectory() as tmp:
        tmp = os.path.realpath(tmp)
        for side in ("base", "head"):
            d = os.path.join(tmp, "installs", side)
            os.makedirs(os.path.join(d, "scripts"))
            os.makedirs(os.path.join(d, "work", "cache", "framework"))
            for f, text in (("scripts/instrument.py", STANDIN.format(side=side)), ("work/app.aot", ""),
                            ("apksim", "#!/bin/sh\n")):
                with open(os.path.join(d, f), "w") as out:
                    out.write(text)
            os.chmod(os.path.join(d, "scripts/instrument.py"), 0o755)
            os.chmod(os.path.join(d, "apksim"), 0o755)
        with open(os.path.join(tmp, "docker"), "w") as f:
            f.write(DOCKER)
        os.chmod(os.path.join(tmp, "docker"), 0o755)
        apk, cfg = os.path.join(tmp, "a.apk"), os.path.join(tmp, "cfg.json")
        open(apk, "w").close()
        with open(cfg, "w") as f:
            json.dump({"anchor": "v0", "pairs": 2, "max_more": 0.6, "shapes": {
                "warm": {"cache": "filled", "classes": ["Warm", "Other"]}, "first": {"cache": "empty", "classes": ["First"]}}}, f)
        for name, kind, env, args, want, words in (
                ("folders, the same cost", "folder", {}, [], 0, ["| warm |", "| first |", "✅"]),
                ("folders, the head costs more", "folder", {"head_COST": "0.45"}, [], 1, ["❌ over budget", "measured again"]),
                ("images, the same cost", "image:", {}, [], 0, ["| warm |", "✅"]),
                ("images, the head costs more", "image:", {"head_COST": "0.45"}, [], 1, ["❌ over budget"]),
                ("advisory", "folder", {"head_COST": "0.45"}, ["--advisory"], 0, ["::warning title=CPU of a test run::this build against v0: warm: over; first: over"]),
                ("a test the anchor skips", "folder", {"base_SKIPS": "Other"}, [], 2, ["Other#t: skipped and passed"]),
                ("an image that does not start", "image:gone-", {}, ["--advisory"], 0, ["Not measured:", "::warning"]),
                ("a build that cannot run the slice", "image:", {"base_STATUS": "1"}, [], 2, ["runs failed", "base: exit 1"]),
                ("folders, --head-burn", "folder", {}, ["--head-burn", "0.4"], 1, ["❌ over budget"]),
                ("images, --head-burn", "image:", {}, ["--head-burn", "0.4"], 1, ["❌ over budget"]),
                ("folders, a first run that hangs", "folder", {"head_NTH": "2 hang"}, ["--timeout", "8"], 0, ["head: no end after 8 s"]),
                ("images, a first run that hangs", "image:", {"head_NTH": "2 hang"}, ["--timeout", "8"], 0, ["head: no end after 8 s"]),
                ("a measured run with other results", "folder", {"head_NTH": "2 skip"}, [], 0, ["other results than in its first run: "]),
                ("no time left", "folder", {}, ["--minutes", "0.0001"], 2, ["no time left to judge it"]),
                ("a shape that is not there", "folder", {}, ["--shape", "frist"], 2, ["no shape 'frist'"])):
            for side in ("base", "head"):
                for f in ("firsts", "hung"):
                    if os.path.exists(os.path.join(tmp, "installs", side, "scripts", f)):
                        os.remove(os.path.join(tmp, "installs", side, "scripts", f))
            where = [f"{o}{w}" for side in ("base", "head") for o, w in
                     ((f"--{side}", ""), ("", os.path.join(tmp, "installs", side) if kind == "folder" else f"{kind}{side}"))]
            r = subprocess.run([sys.executable, os.path.abspath(__file__), *where, "--figure", "cpu", "--config", cfg, apk, apk, *args], text=True,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               env={**os.environ, "PATH": tmp + os.pathsep + os.environ["PATH"], "base_COST": "0.15", "head_COST": "0.15", **env})
            check(name, r.returncode == want and all(w in r.stdout for w in words), f"exit {r.returncode}\n{r.stdout}")
            if "NTH" in str(env):  # one run spoilt, and those after it found the cache their shape asks for
                check(f"{name}: no other run failed", r.stdout.count("FAILED") == 1, r.stdout)
            if "hang" in str(env):
                with open(os.path.join(tmp, "installs", "head", "scripts", "hung")) as f:
                    left = subprocess.run(["ps", "-o", "stat=,pid=,command=", "-p", ",".join(f.read().split())], stdout=subprocess.PIPE, text=True).stdout
                left = [line for line in left.splitlines() if not line.startswith("Z")]  # (Z: ended, not yet reaped)
                check(f"{name}: no process left", not left, "\n".join(left))
            check(f"{name}: no container left", not any(os.path.exists(os.path.join(tmp, x)) for x in ("base", "head")))
        if sys.platform == "darwin" and instructions(os.getpid()):  # (a virtual machine counts none)
            subprocess.run([sys.executable, os.path.abspath(__file__), "--count", tmp, "--burn", "0.2", "/usr/bin/true"], check=True)
            got = [float(open(os.path.join(tmp, n)).read()) for n in os.listdir(tmp) if n.isdigit()]
            check("a spinning process's instructions are counted", len(got) == 1 and 0.05 < got[0] < 50, got)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
