"""instrument.py --suites FILE: several suites in one run (docs/parallel.md "Several suites in one run").

Each suite is an instrument.py of its own, started by this one: what a run is, its isolation, its retries, its report, is
that script's. What is here is what they share: the file that names them, read and checked whole before anything starts;
one budget of processes (the folder of slots APKSIM_JOBS uses, capacity.Gate); the order they start in, the longest first
by remembered times; and one summary, one exit status, one merged XML, one page over the bundles and one "what bounded
this run". A suite tells this run its figures through a file (--suite-report).

Standard library only, and shipped beside instrument.py.
"""
import argparse, html, json, math, os, re, shlex, shutil, signal, subprocess, sys, tempfile, threading, time
import fcntl, hashlib, secrets, stat
import accounting
import affected
import capacity
import suitetimes
import workers
from xml.sax.saxutils import quoteattr
from xml.etree.ElementTree import ParseError

OURS = {"--suites": 1, "--only": "+", "-j": 1, "--xml": 1, "--bundles": 1, "--bundles-local": 1}  # this run's own options
MODES = {"--isolate": 0, "--workers": 1, "--shards": 1}  # how a suite's tests run: its line's, else the command line's
CHANGES = {"--changed": "+", "--diff": 1, "--repo": 1, "--ignore": 1}  # for the suites that have --affected-by
WRITES = ("xml", "bundles", "record_dir", "record_deps", "coverage")  # what two suites cannot both write
LINED_UP = 2.0  # seconds a suite gets to ask for its first slot before the next one starts
ENDS = 90.0  # seconds the suites get to end their processes (containers too) once a signal stops the run


class Wrong(Exception):
    """Something in the file or the options that this run cannot go on with."""


def take(tokens, names):
    """[names]' options, {name: how many values, "+" for all up to the next option}, taken out of [tokens]: (those, as
    (name, values) pairs in order, the other tokens)."""
    taken, rest, i = [], [], 0
    while i < len(tokens):
        name, eq, value = tokens[i].partition("=")
        if "-j" in names and re.fullmatch(r"-j(\d+|auto)", tokens[i]):
            name, eq, value = "-j", "=", tokens[i][2:]
        i += 1
        if name not in names:
            rest.append(tokens[i - 1])
            continue
        values, want = [value] if eq else [], names[name]
        while not eq and i < len(tokens) and (not tokens[i].startswith("-") if want == "+" else len(values) < want):
            values.append(tokens[i])
            i += 1
        if len(values) < (want if want != "+" else 1) or eq and want == 0:
            raise Wrong(f"{name}: {'it takes no value' if want == 0 else 'a value is missing'}")
        taken.append((name, values))
    return taken, rest


def tokens_of(taken):
    return [t for name, values in taken for t in [name] + values]


def uncomment(line):
    """Only a # beginning a word starts a comment. A class#method selector stays intact."""
    quote, escaped, start = None, False, True
    for i, ch in enumerate(line):
        if escaped:
            escaped = False
        elif ch == "\\" and quote != "'":
            escaped = True
        elif quote:
            if ch == quote:
                quote = None
        elif ch in "'\"":
            quote = ch
        elif ch == "#" and start:
            return line[:i], False
        else:
            start = ch.isspace()
            continue
        start = False
    return line, escaped


def lines_of(path):
    """(number, words) of every line of the file that names a suite. One that ends in a backslash goes on in the next."""
    with open(path, encoding="utf-8") as f:
        raw = f.read().splitlines()
    i = 0
    while i < len(raw):
        number = i + 1
        line, continued = uncomment(raw[i])
        while continued and i + 1 < len(raw):
            i += 1
            line, continued = uncomment(line[:-1] + " " + raw[i])
        i += 1
        try:
            found = shlex.split(line)
        except ValueError as e:  # (a quote that is not closed)
            yield number, e
            continue
        if found:
            yield number, found


class Suite:
    """One line of the file, checked. .argv: its instrument.py's arguments; .a: the same, parsed; .passthrough: apksim's."""

    def __init__(self, core, number, found, common, common_options, bundles):
        self.number = number
        m = re.fullmatch(r"([^\s/]*):", found[0])
        self.name, found = (m[1], found[1:]) if m else (None, found)
        own, options = core.split_arguments(found)
        p = core.options(add_help=False)

        def wrong(text):
            raise Wrong(text)
        p.error = wrong
        a = p.parse_args(own)
        self.name = self.name or re.sub(r"[^\w.-]", "_", os.path.splitext(os.path.basename(a.test))[0])
        if not re.fullmatch(r"\w[\w.-]*", self.name):
            raise Wrong(f"'{self.name}': a suite's name is letters, digits, '_', '.' and '-' (files are named by it)")
        if a.replay_worker:
            raise Wrong("--replay-worker runs one test again: give it to instrument.py by itself")
        # The command line's options come first, so that the line's win. Of its mode all or nothing.
        mode, rest = take(common, MODES)
        changes, rest = take(rest, CHANGES)
        if not any(x.split("=")[0] in MODES for x in own):
            own = own + (tokens_of(mode) or ["--workers", "auto"])
        argv = rest + (["--bundles", bundles[0] + "/{suite}"] if bundles[0] else [])
        argv += ["--bundles-local", bundles[1] + "/{suite}"] if bundles[1] else []
        argv += own
        if p.parse_args(argv).affected_by and not (a.changed or a.diff):
            argv += tokens_of(changes)
        self.argv = [x.replace("{suite}", self.name) for x in argv]
        self.passthrough = [x.replace("{suite}", self.name) for x in common_options + options]
        self.a = a = p.parse_args(self.argv)
        self.launcher = shlex.split(a.apksim or "")
        if a.isolate and a.j is None:
            a.j = "auto"
            self.argv += ["-j", "auto"]
        self.auto = {"workers": a.workers == "auto", "shards": a.shards == "auto", "j": a.isolate and a.j == "auto"}
        core.check_auto(a, wrong)
        remembers = core.timings_given(a, wrong)
        # (checked with stand-ins for `auto`, which is sized once every line is known to be right)
        sized = argparse.Namespace(**dict(vars(a), workers=2 if self.auto["workers"] else a.workers, prewarm=a.prewarm or "on",
                                          shards=2 if self.auto["shards"] else a.shards, j=2 if self.auto["j"] else a.j))
        core.check_options(p, sized, self.argv, self.passthrough)
        files = [("--timings", f) for f in a.timings] + [("--affected-by", a.affected_by), ("--mapping", a.mapping)]
        # (a container sees the APKs under other names than this script may)
        here = core.container_run(self.launcher) is None
        for what, f in ([("the app", a.app), ("the test APK", a.test)] if here else []) + files:
            if f and not os.path.isfile(f):
                raise Wrong(f"{what}{':' if ' ' in what else ''} {f} is not there")
        if a.apksim is None:
            check_apksim_options(core, self.passthrough)
        self.times(core, remembers)

    def times(self, core, remembers):
        """.seconds, .longest: what its tests take together and the longest of them, by --timings or else by the times this
        machine remembers; None when neither knows any."""
        a = self.a
        try:
            known = affected.read_timings(a.timings)
            if any(not math.isfinite(t) or t < 0 for t in known.values()):
                raise ValueError("expected finite, nonnegative test times")
        except (ParseError, ValueError, OSError, LookupError) as e:
            raise Wrong(f"--timings: {e}") from e
        kind = "alone" if a.isolate and a.group_size in (None, 1) else "shared"
        if not a.timings and remembers:
            record = suitetimes.suite(suitetimes.folder(capacity.state_folder(core.ROOT)), a.app, a.test)
            known = {t: (f.get(kind) or f.get("shared") or f["alone"])[0] for t, f in (record.read() if record else {}).items()}
        args = {k: core.selectors(v) for k, v in a.e}

        def runs(c, m):  # (as Instrument.java selects; the runner's other filters, annotations and the like, are not known here)
            return (not args.get("class") or c in args["class"] or f"{c}#{m}" in args["class"]) \
                and c not in args.get("notClass", ()) and f"{c}#{m}" not in args.get("notClass", ()) \
                and (not args.get("package") or any(c.startswith(x + ".") for x in args["package"])) \
                and not any(c.startswith(x + ".") for x in args.get("notPackage", ()))
        mine = [s + (workers.ALONE_SECONDS if kind == "alone" else 0) for (c, m), s in known.items() if c and runs(c, m or "")]
        self.seconds = sum(mine) / (a.shards if a.shard is not None and a.shards != "auto" else 1) if mine else None
        self.longest = max(mine, default=None)

    def size(self, m, jobs):
        """The numbers for `auto`, on Machine [m] with [jobs] processes for all the suites: told to the suite, rather than left
        to it, as by the time it starts the others hold part of the memory it would count."""
        a, more = self.a, []
        for option in ("workers", "shards"):
            if self.auto[option]:
                # Before listing, remembered times may cover just one class of a much larger suite.
                n = min(jobs, capacity.shards(m, self.seconds if a.timings else None)[0])
                setattr(a, option, n)
                more += [f"--{option}", str(n)]
        if self.auto["j"]:
            n, pool, _ = capacity.jobs(m)
            a.j = min(n, jobs)
            more += ["-j", str(a.j)] + ([] if a.prewarm else ["--prewarm", str(min(pool, 2 * a.j))])
        self.argv += more
        wide = a.j if a.isolate else a.workers or (a.shards if a.shard is None else 1)
        # The soonest it can end, were it alone: what decides who starts first. One that nothing is known of may be the longest.
        self.least = math.inf if self.seconds is None else max(self.longest, self.seconds / max(1, wide or 1))

    def outputs(self):
        """{the path of something it writes: the option}: --bundles and --record-dir may share a folder."""
        a = self.a
        local = {"bundles": a.bundles_local, "record_dir": a.record_local, "coverage": a.coverage_local}
        return {os.path.abspath(local.get(o) or getattr(a, o)): "--" + o.replace("_", "-") for o in WRITES if getattr(a, o)}


def check_apksim_options(core, options):
    """The options after `--` against the launcher's own list, when it is here (a checkout, a release, the image)."""
    try:
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "launch-options.tsv")) as f:
            known = {row[0]: row[1] for row in (line.rstrip("\n").split("\t") for line in f) if row[0].startswith("--")}
    except OSError:
        return
    i = 0
    while i < len(options):
        kind = known.get(options[i])
        if kind is None:
            raise Wrong(f"after --: {'apksim has no option ' if options[i].startswith('-') else 'not an option: '}{options[i]}")
        i += 1 + {"flag": 0, "value": 1, "pair": 2}.get(kind, 0)
    if i > len(options):
        raise Wrong(f"after --: the last option, {options[-1]}, is missing a value")


def read_suites(core, path, common, common_options, bundles):
    """Every suite of the file, in its order; or Wrong with all that is wrong in it, a line each."""
    problems, found = [], []
    p = core.options(add_help=False)

    def wrong(text):
        raise Wrong(text)
    p.error = wrong
    try:
        p.parse_args(["APP", "TEST"] + common)
    except Wrong as e:
        raise Wrong(f"beside --suites: {e}")
    for number, line in lines_of(path):
        try:
            if isinstance(line, ValueError):
                raise Wrong(str(line))
            found.append(Suite(core, number, line, common, common_options, bundles))
        except Wrong as e:
            problems.append(f"{path}:{number}: {e}")
    names, written = {}, {}
    for s in found:
        if s.name in names:
            problems.append(f"{path}:{s.number}: a suite named {s.name} again (line {names[s.name]}): begin the line with a name, `NAME:`")
            continue
        names[s.name] = s.number
        for out, option in s.outputs().items():
            if out in written:
                problems.append(f"{path}:{s.number}: {option} {out} is written by line {written[out]} too: {{suite}} in a path "
                                "stands for the suite's name")
            written.setdefault(out, s.number)
    if problems:
        raise Wrong("\n".join(problems))
    if not found:
        raise Wrong(f"{path}: no suite in it")
    return found


def write_report(path, results, seconds, account, units, unmatched):
    """What a suite's instrument.py tells the run of them all (--suite-report)."""
    counts = {}
    for _, _, status, *_ in results:
        counts[status] = counts.get(status, 0) + 1
    doc = {"counts": counts, "failed": [[c, m] for c, m, status, *_ in results if status == "failed"], "seconds": seconds,
           "unmatched": unmatched, "units": units, "account": account.figures()}
    with open(path + ".part", "w") as f:
        json.dump(doc, f)
    os.replace(path + ".part", path)


def said(counts):
    return ", ".join(f"{n} {s}" for s, n in sorted(counts.items())) or "no tests"


def tests_text(n):
    return f"{n} test{'' if n == 1 else 's'}"


def nowhere(core, suites, done):
    """{name: its failure's first line} for the names of -e class that every one of [suites] that was given them matched no
    test of. One that --only left out has not said, so a name it was given is not judged."""
    reported = {s.name: report["unmatched"] for s, _, report in done if report}
    given = {s.name: core.class_names(s.a.e) for s in suites}
    return {n: core.UNMATCHED + n for n in dict.fromkeys(n for names in given.values() for n in names)
            if all(n in reported.get(name, ()) for name, names in given.items() if n in names)}


def merge_xml(path, done, seconds, missing):
    """The suites' XML files as one: <testsuites> with each one's <testsuite>, named after the suite, as it wrote it but for
    the paths of bundles and movies, which are relative to the file they are in. Put together as text: a failure's message
    may hold what an XML parser refuses."""
    here = os.path.dirname(os.path.abspath(path))
    totals = {"tests": 0, "failures": 0, "skipped": 0}
    bodies = []
    for s, status, report in done:
        try:
            with open(s.a.xml) as f:
                text = f.read()
            at = text.index('<testsuite name="apksim"')
        except (OSError, ValueError):
            text, at = None, 0
        if text is None or not report:  # (it ended before it could write one)
            totals["tests"] += 1
            totals["failures"] += 1
            bodies.append(f'<testsuite name={quoteattr(s.name)} tests="1" failures="1" skipped="0">\n'
                          f'  <testcase classname="(run)" name={quoteattr(s.name)}><failure message="the suite ended with exit '
                          f'status {status} and no report"/></testcase>\n</testsuite>\n')
            continue
        head = re.match(r'<testsuite name="apksim" tests="(\d+)" failures="(\d+)" skipped="(\d+)"', text[at:])
        for k, n in zip(totals, head.groups()):
            totals[k] += int(n)
        body = f"<testsuite name={quoteattr(s.name)} time=\"{report['seconds']:.3f}\"" + text[at + len('<testsuite name="apksim"'):]
        to = os.path.relpath(os.path.dirname(os.path.abspath(s.a.xml)), here)
        if to != ".":
            moved = quoteattr(to + "/")[1:-1].replace("\\", "\\\\")
            body = re.sub(r'(<property name="apksim\.(?:bundle|recording)" value=")', r"\g<1>" + moved, body)
            body = re.sub(r"<system-out>.*?</system-out>",
                          lambda m: m[0].replace("[[ATTACHMENT|", f"[[ATTACHMENT|{html.escape(to, quote=False)}/"), body, flags=re.S)
        # A suite that matched none of its names kept their failures: those no suite matched are counted once, below.
        for line in missing.values():
            body, n = re.subn(r"  <testcase (?:(?!</testcase>).)*?<failure message=" + re.escape(quoteattr(line))
                              + r">(?:(?!</testcase>).)*</testcase>\n", "", body, flags=re.S)
            if n:
                totals["tests"] -= n
                totals["failures"] -= n
                body = re.sub(r' tests="(\d+)" failures="(\d+)"',
                              lambda m: f' tests="{int(m[1]) - n}" failures="{int(m[2]) - n}"', body, count=1)
        bodies.append(body)
    if missing:
        totals["tests"] += len(missing)
        totals["failures"] += len(missing)
        cases = "".join(f'  <testcase classname="(run)" name={quoteattr(n)}><failure message='
                        f'{quoteattr(f"-e class {n} matches no test in any suite")}/></testcase>\n' for n in missing)
        bodies.append(f'<testsuite name="(-e class)" tests="{len(missing)}" failures="{len(missing)}" skipped="0">\n'
                      f'{cases}</testsuite>\n')
    with open(path, "w") as f:
        f.write('<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="apksim" '
                + " ".join(f'{k}="{n}"' for k, n in totals.items()) + f' time="{seconds:.3f}">\n')
        f.writelines(bodies)
        f.write("</testsuites>\n")


class BundleIndex:
    """The suites' index owns one file. Bind the receipt to its contents, file and directory in the HTML itself."""
    prefix = b"<!doctype html><!-- apksim suites "
    name = "index.html"

    def __init__(self, folder, stack):
        self.folder = folder = folder.rstrip("/") or "/"
        if os.path.islink(folder) or os.path.islink(os.path.normpath(folder)):
            raise Wrong(f"{folder}: choose a bundle directory without a symlink at its root")
        os.makedirs(folder, exist_ok=True)
        self.fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        stack.callback(os.close, self.fd)
        fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        self.root = os.fstat(self.fd)
        self.path = os.path.join(folder, self.name)
        self.previous = self.current()

    def digest(self, info):
        identity = (self.root.st_dev, self.root.st_ino, info.st_dev, info.st_ino, info.st_mode)
        return hashlib.sha256(repr(identity).encode())

    def check_output(self, path):
        if os.path.realpath(path) == os.path.realpath(self.path) or (
                self.previous and os.path.exists(path) and os.path.samefile(path, self.path)):
            raise Wrong(f"{path} is already the suite index")

    def current(self):
        """None for a fresh destination. Never follow or adopt links, copied pages or partial output."""
        try:
            info = os.stat(self.name, dir_fd=self.fd, follow_symlinks=False)
        except FileNotFoundError:
            return None
        problem = f"{self.path}: cannot verify the previous suite index. Choose a fresh bundle directory"
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise Wrong(problem)
        with os.fdopen(os.open(self.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=self.fd), "rb") as f:
            if not os.path.samestat(info, os.fstat(f.fileno())) or f.read(len(self.prefix)) != self.prefix:
                raise Wrong(problem)
            receipt = f.read(64)
            digest = self.digest(info)
            for chunk in iter(lambda: f.read(65536), b""):
                digest.update(chunk)
            if digest.hexdigest().encode() != receipt:
                raise Wrong(problem)
        return info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns

    def publish(self, html):
        name = f".index-{secrets.token_hex(12)}.tmp"
        fd = os.open(name, os.O_WRONLY | os.O_EXCL | os.O_CREAT, 0o666, dir_fd=self.fd)
        info = os.fstat(fd)
        try:
            with os.fdopen(fd, "wb") as f:
                body = b" -->" + html.encode()
                digest = self.digest(info)
                digest.update(body)
                f.write(self.prefix + digest.hexdigest().encode() + body)
            if (not os.path.samestat(self.root, os.stat(self.folder, follow_symlinks=False))
                    or not os.path.samestat(info, os.stat(name, dir_fd=self.fd, follow_symlinks=False))
                    or self.current() != self.previous):
                raise Wrong(f"{self.path}: bundle directory or index changed during the run")
            if self.previous is None:  # refuse a file that appeared after the check
                os.link(name, self.name, src_dir_fd=self.fd, dst_dir_fd=self.fd, follow_symlinks=False)
            else:
                os.replace(name, self.name, src_dir_fd=self.fd, dst_dir_fd=self.fd)
                name = None
        finally:
            try:
                if name and os.path.samestat(info, os.stat(name, dir_fd=self.fd, follow_symlinks=False)):
                    os.unlink(name, dir_fd=self.fd)
            except FileNotFoundError:
                pass


def write_index(index, done):
    """FOLDER/index.html: failed suites first. Without a current report the page could be an earlier run's."""
    folder = index.folder
    rows = []
    for s, status, report in sorted(done, key=lambda d: d[1] == 0):
        local = s.a.bundles_local or s.a.bundles
        page = os.path.relpath(os.path.join(local, "index.html"), folder) if local else ""
        name = html.escape(s.name)
        if report and page and os.path.isfile(os.path.join(folder, page)):
            name = f'<a href="{html.escape(page)}">{name}</a>'
        text = said(report["counts"]) if report else f"ended with exit status {status} and no report"
        rows.append(f'<tr class="{"failed" if status else "passed"}"><td>{name}</td><td>{html.escape(text)}</td></tr>')
    index.publish('<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, '
                  'initial-scale=1"><title>Failure bundles by suite</title><style>body{font:15px system-ui;margin:2em}'
                  'td{padding:.3em 1em .3em 0}.failed td+td{color:#c0392b}</style></head><body><h1>Failure bundles by suite</h1>'
                  "<table>" + "\n".join(rows) + "</table></body></html>\n")


class Runner:
    """The suites' processes, and what they print, each line after its suite's name."""

    def __init__(self, core, suites, env, reports, gate):
        self.core, self.env, self.reports, self.gate = core, env, reports, gate
        self.wide, self.lock = max(len(s.name) for s in suites), threading.Lock()
        self.running, self.statuses, self.stopped = {}, {}, []

    def stop(self, signum, _frame):
        self.stopped.append(signum)

    def say(self, name, text):
        with self.lock:
            sys.stderr.write(f"[{name}]{' ' * (self.wide - len(name))} {text}")
            sys.stderr.flush()

    def start(self, s):
        argv = [sys.executable, os.path.abspath(self.core.__file__), *s.argv, "--suite-report", self.report_of(s)]
        p = subprocess.Popen(argv + (["--"] + s.passthrough if s.passthrough else []), env=self.env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")

        def relay():
            for line in p.stdout:
                self.say(s.name, line if line.endswith("\n") else line + "\n")
        reader = threading.Thread(target=relay, daemon=True)
        reader.start()
        self.running[s.name] = (p, reader)

    def report_of(self, s):
        return os.path.join(self.reports, s.name + ".json")

    def reap(self):
        for name, (p, reader) in list(self.running.items()):
            if p.poll() is not None:
                reader.join(10)
                self.statuses[name] = p.returncode
                del self.running[name]

    def claims(self):
        held, _, waiting = self.gate.usage()
        return held + waiting

    def go(self, suites):
        """Runs them all. The signal that stopped it, or None."""
        for s in suites:
            before = self.claims()
            if self.stopped:
                break
            self.start(s)
            # First come, first served: the next one starts once this one has a slot or stands in line for one.
            late = time.monotonic() + LINED_UP
            while not self.stopped and time.monotonic() < late and self.running[s.name][0].poll() is None and self.claims() <= before:
                time.sleep(0.02)
        while self.running and not self.stopped:
            self.reap()
            time.sleep(0.05)
        if not self.stopped:
            return None
        for p, _ in self.running.values():  # (each ends its own processes, and then itself)
            if p.poll() is None:
                p.send_signal(self.stopped[0])
        late = time.monotonic() + ENDS
        while self.running and time.monotonic() < late:
            self.reap()
            time.sleep(0.05)
        for p, _ in self.running.values():
            p.kill()
        return self.stopped[0]


def plan(core, suites, asked):
    """Sizes the suites (Suite.size), and gives (how many processes run at once over all of them, why, the gate that every
    run with the same folder shares, or None for one of this run's own). [asked]: -j, or None."""
    value = os.environ.get("APKSIM_JOBS", "")
    if value and asked:
        raise Wrong("-j and APKSIM_JOBS both say how many processes run at once: give one of them")
    machines = {}
    for s in suites:
        if s.a.apksim not in machines:
            try:
                machines[s.a.apksim] = core.tests_machine(s.launcher)
            except ValueError as e:  # (an engine that does not answer: no trouble unless something is to be sized)
                if any(s.auto.values()) or (asked or value or "auto") == "auto":
                    raise Wrong(f"line {s.number}: {e}")
                machines[s.a.apksim] = capacity.machine()
    smallest = min(machines.values(), key=lambda m: capacity.budget(m)[0])
    if value:
        try:
            gate = capacity.shared_gate(core.ROOT, value=value, size=lambda: smallest)
        except (ValueError, OSError) as e:
            raise Wrong(str(e))
        jobs, why = int(gate.slots), f"APKSIM_JOBS={value}"
    elif asked in (None, "auto"):
        gate, (jobs, why) = None, capacity.budget(smallest)
    elif asked.isdigit() and int(asked) > 0:
        gate, jobs, why = None, int(asked), f"-j {asked}"
    else:
        raise Wrong(f"-j {asked}: a number of processes, 1 or more, or auto")
    for s in suites:
        s.size(machines[s.a.apksim], jobs)
    return jobs, why, gate


def prepare_reports(suites, merged, source, index):
    """Validate generated paths too before removing stale reports, including a previous merged report."""
    paths = {os.path.realpath(source)}
    for s in suites:
        paths.update(os.path.realpath(p) for p in [s.a.app, s.a.test, *s.a.timings])
    reports = [merged] if merged else []
    for s in suites:
        if merged and not s.a.xml:
            stem, ext = os.path.splitext(merged)
            folder = stem if ext else merged + ".suites"
            s.a.xml = os.path.join(folder, s.name + ".xml")
            s.argv += ["--xml", s.a.xml]
        if s.a.xml:
            reports.append(s.a.xml)
        if s.a.bundles and not s.a.shard_label:
            s.argv += ["--shard-label", s.name]
    for path in reports:
        if index:
            index.check_output(path)
        real = os.path.realpath(path)
        if real in paths:
            raise Wrong(f"{path} is already an input or another report")
        if os.path.isdir(path):
            raise Wrong(f"{path} is a directory")
        paths.add(real)
    for path in reports:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    for path in reports:
        if os.path.isfile(path):
            os.remove(path)


def main(core, argv, options, stack):
    """instrument.py --suites FILE: the run's exit status."""
    def usage(text):
        print(f"instrument.py: error: {text}", file=sys.stderr)
        return 2
    start = time.time()
    try:
        taken, common = take(argv, OURS)
        given = {name: values[-1] for name, values in taken}
        bundles = (given.get("--bundles"), given.get("--bundles-local"))
        suites = read_suites(core, given["--suites"], common, options, bundles)
        only = [n for name, values in taken if name == "--only" for n in values]
        missing = [n for n in only if n not in {s.name for s in suites}]
        if missing:
            raise Wrong(f"--only {' '.join(missing)}: {given['--suites']} has {', '.join(s.name for s in suites)}")
        everyone, suites = suites, [s for s in suites if not only or s.name in only]
        jobs, why, gate = plan(core, suites, given.get("-j"))
    except OSError as e:
        return usage(f"--suites: {e}")
    except Wrong as e:
        return usage(str(e))
    folder = given.get("--bundles-local") or given.get("--bundles")
    try:
        index = BundleIndex(folder, stack) if folder else None
        if index:
            for s in suites:
                for path in s.outputs():
                    index.check_output(path)
    except (Wrong, OSError) as e:
        return usage(f"--bundles {folder}: {e}")
    merged = given.get("--xml")
    try:
        prepare_reports(suites, merged, given["--suites"], index)
    except (Wrong, OSError) as e:
        return usage(f"--xml: {e}")
    first = sorted(suites, key=lambda s: -s.least)
    print(f"{len(suites)} suite{'' if len(suites) == 1 else 's'}, at most {jobs} process{'' if jobs == 1 else 'es'} at once ({why}): "
          + ", ".join(s.name + (f" ({s.seconds:.0f} s of tests)" if s.seconds is not None else " (no times yet)") for s in first),
          file=sys.stderr, flush=True)
    here = tempfile.mkdtemp(prefix="instrument-suites-")
    try:
        folder = gate.folder if gate else os.path.join(here, "jobs")
        gate = gate or capacity.Gate(jobs, folder=folder)
        runner = Runner(core, suites, dict(os.environ, APKSIM_JOBS=str(jobs), APKSIM_JOBS_DIR=folder), here, gate)
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(sig, runner.stop)
        account = accounting.Account()
        account.begin(start)
        stopped = runner.go(first)
        if stopped:
            return 128 + stopped
        done, units = [], 0
        for s in suites:
            try:
                with open(runner.report_of(s)) as f:
                    report = json.load(f)
                account.absorb(report["account"], s.name)
                units += report["units"] or sum(1 for t in report["account"]["turns"] if not t[3])
            except (OSError, ValueError):
                report = None
            done.append((s, runner.statuses[s.name] or (0 if report else 1), report))
        seconds = time.time() - start
        return finish(given, done, seconds, account, units, jobs, index, nowhere(core, everyone, done))
    finally:
        shutil.rmtree(here, ignore_errors=True)


def finish(given, done, seconds, account, units, jobs, index, missing):
    """The summary, what bounded the run, and the merged files: the exit status."""
    wide, counts = max(len(s.name) for s, _, _ in done), {}
    print()
    for s, status, report in done:
        if report:
            for k, n in report["counts"].items():
                counts[k] = counts.get(k, 0) + n
            text = f"{tests_text(sum(report['counts'].values()))} in {report['seconds']:.1f} s: {said(report['counts'])}"
            text += f" (exit status {status})" if status and not report["failed"] else ""
        else:
            text = f"ended with exit status {status} and no report"
        print(f"{'FAILED' if status else 'ok    '} {s.name:{wide}}  {text}")
        for c, m in (report or {"failed": ()})["failed"][:20]:
            print(f"         {c}#{m}")
        if report and len(report["failed"]) > 20:
            print(f"         and {len(report['failed']) - 20} more")
    bad = [s.name for s, status, _ in done if status]
    for n in missing:
        print(f"FAILED -e class {n} matches no test in any suite")
    print(f"{len(done)} suite{'' if len(done) == 1 else 's'}, {tests_text(sum(counts.values()))} in {seconds:.1f} s: {said(counts)}"
          + (f"; {len(bad)} suite{'' if len(bad) == 1 else 's'} failed" if bad else ""), flush=True)
    shared = bool(os.environ.get("APKSIM_JOBS"))
    auto = os.environ.get("APKSIM_JOBS") == "auto" or not shared and given.get("-j", "auto") == "auto"
    try:
        r = None if account.error else account.report(jobs, "APKSIM_JOBS" if shared else "-j", units=units, auto=auto)
        if r:
            print("\n".join(accounting.lines(r)), file=sys.stderr)
        elif account.error:
            print(f"instrument.py: could not say what bounded the run ({account.error})", file=sys.stderr)
    except Exception as e:  # (it only observes: the run's result stands)
        print(f"instrument.py: could not say what bounded the run ({type(e).__name__}: {e})", file=sys.stderr)
    if given.get("--xml"):
        merge_xml(given["--xml"], done, seconds, missing)
    if index:
        try:
            write_index(index, done)
        except (Wrong, OSError) as e:
            print(f"cannot publish {index.path}: {e}", file=sys.stderr)
            return 1
        print(f"failure bundles by suite: {index.path}", file=sys.stderr)
    if bad:
        print(f"to run the failed suites again: add --only {' '.join(bad)}", file=sys.stderr)
    return 1 if bad or missing else 0
