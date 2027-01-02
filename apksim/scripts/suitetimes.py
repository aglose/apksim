"""Every suite's test times, kept from one instrument.py run to the next (docs/parallel.md "Remembered times").

A run that finishes adds its tests' times to a record in the state folder, and the next --workers run of the suite that is
given no --timings cuts its units by them and starts the longest first. What --shards runs, on one machine or on a CI
matrix's, never depends on them (instrument.py's recalled()).

It only ever saves time, so nothing here fails a run or says a word: a folder that cannot be written, a damaged record,
APKs that cannot be read here (--apksim "docker run ..." names them as the container sees them) are a run without.

A record is one JSON file a suite, TESTPACKAGE-HASH.times.json:

    {"format": 1, "app": ..., "test": ..., "classes": {CLASS: {METHOD: {"day": D, "shared": [S, CPU], "alone": [S, CPU, MB]}}}}

[S] the test's own seconds, [CPU] its process's CPU seconds (its share of them), [MB] that process's peak memory; CPU and
MB are null when not known. "shared": in a process that other tests ran in. "alone": in one of its own, where the app's
code is cold. [D] the day it last ran (days since 1970). Standard library only, and shipped beside instrument.py.
"""
import hashlib, importlib.util, json, math, os, re, tempfile, time, zipfile
if os.name == "nt":
    import msvcrt
else:
    import fcntl

FORMAT = 1
KEEP = 0.5  # of a test's earlier figure, when it is measured again
FORGET_DAYS = 60  # a test, or a whole suite, that has not run for so long is dropped
MOST_TESTS = 20_000  # in one record, the ones that ran last
MOST_SUITES = 100  # records in the folder, the ones written last
MOST_BYTES = 16 << 20  # a larger file is none of ours
LOCK_SECONDS = 2.0  # how long a run waits for another one that is writing, before it leaves its times out
NAME = re.compile(r"[\w.]{1,100}-[0-9a-f]{12}\.times\.json")


def folder(state):
    """Where the records are: `timings` in the state folder [state], or $APKSIM_TIMINGS; None when that is `off`."""
    said = os.environ.get("APKSIM_TIMINGS", "")
    return None if said == "off" else said or os.path.join(state, "timings")


def package(apk):
    """The package an APK's manifest names. OSError, ValueError and the like when it cannot be read."""
    spec = importlib.util.spec_from_file_location(
        "subsystem_audit", os.path.join(os.path.dirname(os.path.abspath(__file__)), "subsystem-audit.py"))
    audit = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(audit)
    with zipfile.ZipFile(apk) as z:
        for tag, attributes in audit.parse_axml(z.read("AndroidManifest.xml")):
            if tag == "manifest" and attributes.get("package"):
                return str(attributes["package"])
    raise ValueError(f"{apk}: no package")


def suite(where, app, test):
    """The Suite of these two APKs in the folder [where], or None: nothing to remember it by, or in."""
    if not where:
        return None
    try:
        return Suite(where, package(app), package(test))
    except Exception:  # (whatever a file that is no APK makes of the manifest reader)
        return None


def figures(of):
    """[of], a list from a record, as [seconds, CPU seconds or None, MB or None]; None if it is none of ours."""
    if not isinstance(of, list) or not of:
        return None
    of = [float(n) if type(n) in (int, float) and abs(n) < 1e9 and n >= 0 else None for n in (of + [None, None])[:3]]
    return None if of[0] is None else of


def merged(old, new):
    """A figure measured again: halfway from what was known, so that one run on a busy machine moves it only so far, and a
    test that did change is three quarters known after two."""
    return [n if o is None else o if n is None else KEEP * o + (1 - KEEP) * n for o, n in zip(old or [None] * 3, new)]


class Suite:
    def __init__(self, where, app, test):
        self.where, self.app, self.test = where, app, test
        key = hashlib.sha256(f"{app}\0{test}".encode()).hexdigest()[:12]
        self.path = os.path.join(where, f"{re.sub(r'[^A-Za-z0-9_.]', '_', test)[:100]}-{key}.times.json")

    def read(self):
        """{(class, method): {"day": D, "shared": figures, "alone": figures}} with at least one of the two; empty for a
        record that is missing, damaged or another program's."""
        out = {}
        try:
            if os.path.getsize(self.path) > MOST_BYTES:
                return out
            with open(self.path, encoding="utf-8") as f:
                doc = json.load(f)
            if not isinstance(doc, dict) or [doc.get(k) for k in ("format", "app", "test")] != [FORMAT, self.app, self.test]:
                return out
            for c, methods in doc["classes"].items():
                for m, known in methods.items():
                    kept = {k: figures(known.get(k)) for k in ("shared", "alone")}
                    kept = {k: v for k, v in kept.items() if v}
                    if kept and type(known.get("day")) is int:
                        out[(c, m)] = dict(kept, day=known["day"])
        except (OSError, ValueError, LookupError, AttributeError, TypeError, RecursionError):
            return {}
        return out

    def add(self, ran, today=None):
        """Adds a run's figures, {(class, method): ("shared" or "alone", [seconds, CPU, MB])}, to the record. Runs of the
        suite that end together each add theirs: read, merged and put in place under the folder's lock. Whether it is
        kept."""
        today = int(time.time() // 86400) if today is None else today
        try:
            try:
                os.mkdir(self.where)  # (not the state folder itself: a checkout that only holds the scripts has none)
            except FileExistsError:  # (asking first would lose the times of one of two runs that both make it)
                pass
            with open(os.path.join(self.where, "lock"), "a") as lock:
                late = time.monotonic() + LOCK_SECONDS
                while True:  # (not a blocking flock: a run stopped with the lock must not hold up this one's end)
                    try:
                        if os.name == "nt":
                            lock.seek(0)
                            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                        else:
                            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        break
                    except (BlockingIOError, PermissionError):
                        if time.monotonic() > late:
                            return False
                        time.sleep(0.02)
                tests = self.read()
                for t, (how, new) in ran.items():
                    known = tests.setdefault(t, {})
                    known[how], known["day"] = merged(known.get(how), new), today
                recent = sorted((t for t in tests if abs(today - tests[t]["day"]) <= FORGET_DAYS),
                                key=lambda t: -tests[t]["day"])[:MOST_TESTS]
                classes = {}
                for c, m in sorted(recent):
                    classes.setdefault(c, {})[m] = {k: v if k == "day" else [None if n is None else round(n, 3) for n in v]
                                                    for k, v in tests[(c, m)].items()}
                self.write({"format": FORMAT, "app": self.app, "test": self.test, "classes": classes})
                self.prune()
            return True
        except (OSError, ValueError):
            return False

    def write(self, doc):
        fd, beside = tempfile.mkstemp(dir=self.where, prefix=".times-")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(doc, f, separators=(",", ":"))
            os.chmod(beside, 0o644)  # (a folder that containers with other users share)
            os.replace(beside, self.path)
        except BaseException:
            os.unlink(beside)
            raise

    def prune(self):
        """Removes the records of suites that have not run for long, or are too many, and what a killed run left half
        written (the lock is held: nobody is writing now). Only files named as ours go."""
        for n in os.listdir(self.where):
            if n.startswith(".times-"):
                os.unlink(os.path.join(self.where, n))
        found = sorted(((os.path.getmtime(p), p) for p in (os.path.join(self.where, n) for n in os.listdir(self.where)
                                                           if NAME.fullmatch(n))), reverse=True)
        for n, (written, path) in enumerate(found):
            if n >= MOST_SUITES or time.time() - written > FORGET_DAYS * 86400:
                os.unlink(path)
