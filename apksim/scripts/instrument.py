#!/usr/bin/env python3
"""Runs an app's androidTest APK on apksim, as `am instrument` (with the AndroidX Test Orchestrator, --isolate).

Usage: instrument.py APP.apk TEST.apk [--engine apksim|art] [--isolate [--run-ignored] [--prewarm on|off|N]
                      [--group-size N [--group-seconds T] [--isolate-classes REGEX]... [--retry-isolated N]]] [-j N|auto] [--shards N|auto [--timings XML]... [--shard I]] [--xml FILE]
                     [--workers N|auto [--recycle-tests N] [--recycle-seconds T] | --replay-worker XML CLASS#METHOD]
                     [--prepare on|off]
                     [--record-deps FILE | --affected-by FILE (--changed PATH... | --diff REV) [--ignore GLOB]...]
                     [-e KEY VALUE]... [--apksim CMD] [--bundles DIR [--bundles-local PATH] [--shard-label NAME]] [--test-timeout SEC]
                     [--record failed|all --record-dir DIR [--record-local PATH] [--record-size WxH] [--record-fps N]
                     [--record-format avi|mp4]]
                     [--grant-permissions]
                     [--coverage DIR [--coverage-local PATH] [--mapping FILE] [--source-prefix P]]
                     [-- APKSIM_OPTION...]
       instrument.py --suites FILE [--only NAME...] [-j N|auto] [--xml FILE] [--bundles DIR [--bundles-local PATH]] [OPTION...]
                     [-- APKSIM_OPTION...]   (several suites in one run: docs/parallel.md "Several suites in one run")

Without --isolate every test runs in one process (Robolectric resets the framework and app data between tests, but
the app's own statics carry over). If that process ends before every test has a result (a native crash or abort, or
apksim's Timeout watchdog ending a test that ignores interrupts past its timeout), the test that was running is
reported failed, with the exit status and the tail of the process's stderr, and the tests with no result yet run in a
new process, again until each has one. Which tests those are comes from listing the suite (`-e log true`, with the
same -e arguments) once the first process has died, so a run that does not crash pays nothing for it (nor one
that reports a result for every test it announced: a class that failed in @BeforeClass reports one Class#null for all
its tests, so a run with one and fewer results than tests is listed, to tell which tests have none); the rest is
passed as `-e class` (whole classes where none of their tests ran, else Class#method), the other -e arguments kept,
in chunks short enough for one argument. A comma in a name (Parameterized's `test[0: x, y]`) is written `\\,` and a
backslash `\\\\`: apksim's -e class/notClass read those escapes (a device's runner has none; --isolate uses them too). No test with a result runs again. A new process that adds no result
(a crash at startup) ends the run: the tests still without one are reported failed as not run.
A name of `-e class` (Class or Class#method) that matches no test fails the run in every mode: apksim reports it as one
failed test, and where a listing gave the tests, it is failed from there, once, and gets no process.
With --isolate each test runs in a process of its own, N at a time, as the Orchestrator with clearPackageData does. Like the Orchestrator's runner side, it leaves a listed
`initializationError` (a Parameterized class with no parameters) out, with a warning naming the class; `--keep-class-errors` keeps it.
A test @Ignore'd on its method or class is reported ignored without a process (the listing asks apksim for them with
`-e apksimListIgnored true`); one that skips only at run time (an assumption) still gets its process. `--run-ignored`
gives each a process, as the Orchestrator does (apksim sets up no runner listeners in a process whose every test is
ignored, so the app's own listeners do not hear of them either way).
--prewarm on|off|N (with --isolate; default on): a pool of test processes started ahead, twice -j of them (N with a number),
each booting what no test decides (the JVM, the APKs' classes, the sandbox, native runtime and a plain Application)
and then waiting for its test, which it reads on stdin (apksim's --pooled; `docker run` gets -i for it). A process taken
for a test is replaced at once, so the next one boots while that test runs. Each still runs one test and exits, with
the run's whole command line (-e arguments, --jvm options, bundles, recordings) as a cold one; start-up is then counted
from the hand-over. A pooled process that dies or hangs is handled as a cold one would be (docs/test-pool.md).
-j auto, --shards auto and --workers auto choose the number for this machine (its cores and memory, or the container's
limits: capacity.py; with --apksim "docker run ...", the engine's machine, as `docker info` gives it), and print it with the
reason; -j auto also keeps the pool to what fits in memory. Without -j: a third of the cores, 4 at most.
APKSIM_JOBS=N (or auto) in the environment is one budget for every instrument.py on this machine that has it: at most N
processes run at once over all of them, first come, first served (one of --workers keeps its slot while there is work), and
with a number -j is N by default (docs/parallel.md "One budget for several runs").
--reap-early SEC: the slot is free once a process has printed its result and exit status (apksim prints the status
ahead of its teardown: class cache save, scratch removal), and the process ends in the background, killed after SEC s;
nothing it writes after that counts, so it is for outputs written before the result (bundles, recordings, test outputs).
Little to gain: a process is gone within ~0.1 s of its result since it no longer waits in the JVM's exit (docs/perf-plan.md).
--exit-marks shows where a process's exit time went.
Groups (--isolate only; a mode between a process per test and one per shard): `--group-size N` runs up to N tests of one class in a
process, then it exits (`-j` of them at a time, from the pool as before), and `--group-seconds T` also ends a group once its
tests' measured times (--timings; a test with none counts as the median) reach T s. Groups are cut from each class's tests in the
suite's order, and --shards N --shard I then give whole groups to machines, longest first by the groups' measured time (by
count without --timings), so a class's group stays on one machine. A group's starts follow
--order by the group's total time. `--isolate-classes REGEX` (repeatable; Python re.search on the class name) keeps those classes
on a process per test in the same run. `--retry-isolated N`: a test that failed in a group (or in a process that died) runs again
in a process of its own, up to N times, and the last attempt wins (a group's tests that never started because its process died
always get a process each: that is their first run, not a retry); the JUnit entry has `apksim.retried` (attempts) and
`apksim.shared_failure` (the first failure's message), and a retry that passes removes the first attempt's bundle and movie. A
test that fails in a process of its own is not retried. Each process's CPU seconds (user + system) are in the JUnit XML
as `apksim.cpu_seconds`, a group's divided over its tests with `apksim.group_tests` (its size) beside it, a worker's
by unit (docs/workers.md), a retried
test's attempts added up, and its peak resident memory as `apksim.peak_rss_mb` (a group's is its process's; the largest
attempt's; of --workers' tests only those that had a process to themselves). Neither is there with an `--apksim "docker ..."`: they would be the client's, not the container's. A group's process that dies, hangs or
fails at exit after its tests all reported gets a failed "(run)" entry, and a class-level failure beside them (@AfterClass)
a Class#null entry; neither is retried. A grouped test's time in the XML is the test's own; a test alone in its process
has the whole process's (start-up and exit included), so take --timings from a run of the same mode. Each test's line on stderr, and its JUnit entry (properties `apksim.startup_seconds`: spawn, or a
pooled process's hand-over, to the test's start, `apksim.exit_seconds`: its end to the process exiting;
`apksim.pooled` when a pre-warmed process ran it), show where its process's time went.
With --shards N the suite is split over N processes running at once, each given AndroidJUnitRunner's
`-e numShards N -e shardIndex I` (a test's shard comes from its name's hash) and each recovering from a crash as one
process does; their results make one report. A shard's tests share its process (statics carry over within it), so a
suite that passes in one process passes sharded unless its tests depend on running after one another.
With --workers N, N processes stay up and each takes the next unit, a class or a slice of one, when it has finished one,
until none is left, so no process is out of work long before the others (docs/workers.md, scripts/workers.py). What a worker
shares is what a shard shares. --timings starts the longest units first and cuts classes by measured time; --group-size and
--group-seconds set the cut; --isolate-classes and --retry-isolated are as for groups; --shards N --shard I gives this machine its
share. --recycle-tests N or --recycle-seconds T ends a process after that many tests or seconds, and one booted ahead
(--prewarm) takes over. A process that dies or hangs fails the test it was running; the tests it had not started go back in the
queue. A class that cannot run (initializationError) fails, as in one process. Each JUnit entry says where
the test ran (apksim.worker, worker_process, worker_unit, worker_position), and
--replay-worker XML CLASS#METHOD runs that test again after the tests its worker ran before it, in one process.
--prepare on|off (default on; only where processes run at once: --isolate with -j over 1, --shards, --workers over 1): the APKs' caches
(translated classes, libraries, resources) are filled once before the tests, by the process that lists the suite or one
of its own (apksim --prepare), and the run says so when there was something to fill. Left to the tests, processes
started together on an empty cache each translate the same classes, on their first tests' clocks. With `--apksim "docker run
..."` only when a folder is mounted over the image's cache (docs/parallel.md "A machine's first run").
--grant-permissions: every test starts with the runtime permissions the app's manifest asks for granted, as after the
`adb install -g` Android Gradle's connected tests do (apksim's --permissions grant); without it they start denied.
--test-timeout SEC (default 900, 0 for none): a process that goes SEC seconds without a test starting or ending (a
test hung past its own JUnit timeout: in teardown, or ignoring interrupts where apksim's watchdog cannot see it) is
killed and handled as one that died: the running test fails "timed out after SEC s" with the stacks of the threads
running JUnit code (a SIGQUIT thread dump taken just before; each from its header down, cut at the bottom) and then
the stderr tail (a stack it would start inside of is kept from its header too), and the rest run in a new process.
The kill takes the process group (each process gets one of its own) and, when --apksim is `docker|podman run`, the
container too (`docker rm -f`, by a --cidfile this script adds): killing the client leaves a container running. Every
process gets its own cidfile (docker refuses one that exists): a --cidfile in --apksim is taken out, and the ID of the
last container to end is written there.
At its end every run prints what bounded it on stderr, with the same figures on the XML's testsuite as `apksim.run.*`
properties: slots busy and idle, cores busy, memory, the time before the first test and after the slots ran out of work, the
longest test, and, when the figures are clear, the limit in one line (accounting.py; docs/parallel.md "What bounded a run").
-e passes am instrument arguments (class, notClass, package, notPackage, annotation, notAnnotation, and any others the
tests read).
Options after -- go to apksim, e.g. `-- --device tablet`. Exits 1 if any test failed, or if a process did not account
for its tests (no INSTRUMENTATION_CODE, fewer results than numtests, or a failing exit with no failed test) and no
test was running to put that on (it died between tests, at startup or at exit): the report then lists a failed
"incomplete" entry for that process, even when the tests left all pass in the next one.
--apksim runs another apksim, such as the Linux image: `--apksim "docker run --rm -v $PWD/out:/work apksim:ci"`
with APP and TEST given relative to the mounted folder (the image's working directory).
--bundles DIR: failure bundles (apksim's --bundles, docs/plan.md phase 5) in DIR, which every process gets: each
failing test's screen, tree, log, threads and repro.sh in DIR/<class>/<method>-<hash>/. A test whose process died
gets failure.txt (if apksim wrote none) and process.txt (exit status, stderr tail). The JUnit XML links each bundle
(a property, and screen.png as a [[ATTACHMENT|...]] in system-out, relative to the XML), and DIR/index.html shows
them all. With --apksim, DIR is the path that apksim sees (relative to the mounted folder) and --bundles-local the
same folder here. apksim's other bundle options (--bundles-on all, --bundles-max N, --bundles-redact REGEX) go after --
(the redactions apply to process.txt too).
For --bundles, --record-dir and --coverage, give empty directories or unchanged outputs from a completed run with
the same output types. The runner clears only verified outputs. Use new directories after interruption or manual edits.
Bundles and movies may share a directory. Keep coverage and other files separate.
--record failed|all --record-dir DIR: a movie of each test (apksim's TestRecorder, issue 132), headless: Motion-JPEG
DIR/<class>/<method>-<hash>.avi (the bundle folder's name), kept for a failed test, or for every test with `all`, and
linked from the JUnit XML (a property, and a [[ATTACHMENT|...]] in system-out, relative to the XML). It works with or
without --isolate and --bundles (the movie may share the bundles folder). A test run has no display loop: a frame is
drawn after a window traversal, at most --record-fps (default 15, up to 30) times a second of real time, fitted into
--record-size WxH (default 1280x720, never enlarged); a still screen repeats its last frame, so the movie runs in real
time, and a test that never shows a window has none. The movie of a test whose process died or was killed is
unfinished (no index). With --apksim, DIR is the path apksim sees and --record-local the same folder here.
--record-format mp4 writes DIR/<class>/<method>-<hash>.mp4 instead (issue 454): H.264 (avc1, yuv420p, even sizes, the
--record-fps rate with a frame the encoder skips shown twice as long, moov before mdat), encoded by apksim's own encoder (VideoToolbox on the Mac, OpenH264 in the Linux image), so a
browser plays it and no ffmpeg is needed. Where no encoder opens (Linux without libopenh264) apksim says so once on stderr
and writes the AVI for that run. Beside each kept movie, <method>-<hash>.json has {"start_epoch_ms", "duration_ms", "fps",
"width", "height", "format"}: start_epoch_ms is the wall-clock time of the movie's first frame (t = 0), and the JUnit XML
carries it as the property apksim.recording.startEpochMs next to apksim.recording (the movie itself, .mp4 or .avi).
Test impact and balanced shards (docs/affected-tests.md):
--record-deps FILE records which of the app's and the tests' classes each test runs code of, into FILE.
--affected-by FILE with --changed PATH... (or @LIST, a file of paths) or --diff REV (`git diff --name-only REV`, e.g.
`origin/main...HEAD`; --repo DIR for another checkout) runs only the tests that reached a class compiled from a changed
Kotlin or Java file, plus tests FILE has no record of; any other change (resources, manifests, build files, assets, a
source file of no class the recording knows) runs everything. --ignore GLOB leaves out changed paths that cannot affect
the tests (docs, JVM unit tests: `--ignore '*.md' --ignore '*/src/test/*'`).
--timings XML (an earlier run's --xml; repeatable) makes --shards split the tests by their measured times, longest first,
each shard given an `-e class` list, instead of by hash. --shard I runs only shard I (0-based) of the N, for CI jobs
on separate machines; every job must be given the same suite, timings and change.
Every run leaves its tests' times in apksim's state folder, and --workers without --timings plans by them and says so
(suitetimes.py; docs/parallel.md "Remembered times"); not with --shards N --shard I, whose machines must cut the suite alike.
--timings off neither uses nor keeps them, nor does APKSIM_TIMINGS=off in the environment; APKSIM_TIMINGS=DIR keeps them in DIR.
With --isolate, --shards N --shard I (required: the processes are the tests, so there is no "all shards at once") runs
shard I's tests, balanced by the same rule (by count without timings), each in its own process, -j at a time. With
--timings --isolate orders the starts by --order: `interleave` (default) alternates the longest and the shortest test, so
long tests start early but not together (stacked at the start, a machine's heaviest tests can slow each other past a
test's own timeout); `longest-first`; `suite` keeps the suite's order.
"""
import argparse, collections, concurrent.futures, functools, glob, hashlib, html, json, os, re, shlex, shutil, signal, subprocess, sys, tempfile, threading
import contextlib, stat, time
import accounting
import affected
import capacity
import coverage
if os.name == "nt":
    import _winapi, msvcrt
else:
    import fcntl, suites
import suitetimes
import workers
from xml.sax.saxutils import escape, quoteattr

ROOT = os.path.dirname(os.path.abspath(sys.argv[0])) + "/.."
CODES = {0: "passed", -2: "failed", -3: "ignored", -4: "skipped"}


LAUNCHER = [ROOT + "/apksim"]
ENGINE = "apksim"
RECORDED = []  # --record-deps: each process's dependency lines, taken out of its output


MARKS = {}  # --exit-marks: (class, method) -> what apksim reported of its exit
PHASES = {}  # --isolate: (class, method) -> (start-up, test, exit) seconds of its process, for the report
CPU = {}  # --isolate, --workers: (class, method) -> [([CPU seconds, peak MB] or Nones, how many tests share them)]: parts to add up
GROUPED = {}  # --isolate --group-size: (class, method) -> how many tests ran in its process
RETRIED = {}  # --retry-isolated: (class, method) -> (attempts, the first failure's message)
RETRY_BUNDLES = {}  # ART: the last capture set aside while an isolated retry writes its own
STALE_RECORDINGS = set()  # ART could not clear the previous attempt's movie or sidecar
POOLED = set()  # --isolate: (class, method) of the tests a pre-warmed process (--prewarm) ran
EXIT_MARKS = False  # --exit-marks: apksim reports where its exit time goes (stderr, shown per test)
REAP_EARLY = 0  # --reap-early SEC (--isolate): a process counts as done once it has reported its exit status; its teardown gets SEC s
TEST_TIMEOUT = 900  # --test-timeout: seconds a process may go without a test starting or ending (0: no limit)
REAPERS = []  # --reap-early: the threads finishing processes that reported their result
LIVE = {}  # the processes running now: {Popen: its kill()}, for an interrupt (they are not in our process group)
# Held while a process starts and is entered in LIVE, and while stopping takes LIVE: so every process is either in
# what stopping kills or never starts. Reentrant: the signal handler runs on the main thread, which may hold it.
LIVE_LOCK = threading.RLock()
STOPPING = []  # the signal stopping the run, once one has: no process starts after it
MAIN_SPAWNING = [False]  # the main thread is between starting a process and entering it in LIVE
ACCOUNT = accounting.Account()  # every process's CPU, memory and time in a slot, for the block at the end of a run
SPAWN_DELAY = float(os.environ.get("INSTRUMENT_CHECK_SPAWN_DELAY", 0))  # instrument-check.py: widen that window
CLEANUP_DELAY = float(os.environ.get("INSTRUMENT_CHECK_CLEANUP_DELAY", 0))  # and the main thread's container cleanup
IN_STOP = [False]  # stop() is under way: a second signal changes nothing
SIGNAL_AGAIN = 0.2  # seconds a signal's handler gets to run before the signal is sent again (repeat_signals)
WAITED = []  # with APKSIM_JOBS: the seconds each process (with --workers, each worker) waited for its slot
REMEMBERED = [None]  # this suite's record of test times (suitetimes.Suite), or None
RECALLED = [False]  # this run was planned by it
GATES = []  # with APKSIM_JOBS: the budget every process takes its slot from, and the one its pools' waiting processes do
CONTAINER_TOOLS = ("docker", "podman", "nerdctl")


def container_run(cmd):
    """Where `run` is when [cmd] starts a container (`docker [OPTIONS] run ...`): its index, else None."""
    for i, w in enumerate(cmd):
        if os.path.basename(w) in CONTAINER_TOOLS:
            return next((j for j in range(i + 1, len(cmd)) if cmd[j] == "run"), None)
    return None


def fit_chars(t, limit):
    """[t], a stack's text, cut at the bottom at a line boundary to at most [limit] characters (and the marker)."""
    lines = t.split("\n")
    out, size, n = [], 0, 0
    while n < len(lines) - 1 and size + len(lines[n]) + 1 <= limit - 80:
        out.append(lines[n])
        size += len(lines[n]) + 1
        n += 1
    out = out or [lines[0][:limit - 80]]
    return "\n".join(out) + f"\n\t[... {len(lines) - len(out)} more lines of this stack]"


def thread_dump_tests(dump):
    """From a JVM thread dump, the stacks of the threads in JUnit code (the hung test's, a timeout's watchdog), else all."""
    threads = [t for t in "\n".join(dump).split("\n\n") if t.lstrip().startswith('"')]
    picked = [t.strip("\n") for t in threads if "org.junit." in t] or [t.strip("\n") for t in threads]
    # Each thread whole at the top (its header and top frames: what it is doing), cut at the bottom, so that one deep
    # stack does not push the others' tops out of the text.
    picked = [trimmed_stack([line + "\n" for line in t.split("\n")]).rstrip("\n") for t in picked]
    text, kept = "", 0
    for t in picked:
        if not text and len(t) > 30_000:  # even the first: 100 lines of long names can pass the limit
            t = fit_chars(t, 30_000)
        if text and len(text) + 2 + len(t) > 30_000:
            break
        text, kept = (text + "\n\n" + t if text else t), kept + 1
    return text if kept == len(picked) else text + f"\n\n[... {len(picked) - kept} more threads]"


def spawn(app, test, extra_args, apksim_opts, pooled=False, booted=None):
    """Starts `apksim --instrument TEST [-e KEY VALUE]... OPTIONS APP` in a process group of its own, entered in LIVE,
    its stderr read as it comes. A namespace: .p (the Popen), .kill() (its group, and its container), .err (stderr's
    chunks so far), .reader (that thread), .after_exit(timed_out) (the container's and cidfile's cleanup once it has
    ended), .ready (an Event: a pooled process has booted, or its stderr ended). [pooled]: a process of the --prewarm
    pool, started with `--pooled` (and `docker run -i`): it boots, then reads its test's -e pairs on stdin (hand_over);
    "--test-worker" for a process of --workers instead.
    [booted]: called once it has, or has ended."""
    launcher, user_cidfile = list(LAUNCHER), None
    # A container outlives its client (SIGKILL is not passed on): each process gets a cidfile of its own, so that a
    # kill can end its container. Docker refuses to run with a cidfile that exists, so a --cidfile in --apksim would
    # fail every process after the first (other shards, -j, a relaunch after a crash): it is taken out, and the last
    # container's ID written there instead, once its process has ended.
    run, cidfile, cid_dir = container_run(launcher), None, None
    if run is not None:
        i = run + 1
        while i < len(launcher):
            if launcher[i] == "--cidfile" and i + 1 < len(launcher):
                user_cidfile = launcher[i + 1]
                del launcher[i:i + 2]
            elif launcher[i].startswith("--cidfile="):
                user_cidfile = launcher[i].split("=", 1)[1]
                del launcher[i]
            else:
                i += 1
        cid_dir = tempfile.mkdtemp(prefix="instrument-cid-")
        cidfile = os.path.join(cid_dir, "cid")
        # (-i: a pooled process's stdin, where its test comes, must reach the container)
        launcher = launcher[:run + 1] + ["--cidfile", cidfile] + (["-i"] if pooled else []) + launcher[run + 1:]
    # Only the runner's blocks describe tests. A test's sendStatus can use the very same keys and codes.
    cmd = launcher + ["--instrument", test, "--jvm", "-Dapksim.runnerStatusOnly=true"]
    if ENGINE == "art":
        cmd += ["--engine", "art", "--headless"]
    # Windows Java can replace non-ANSI characters in argv with '?' and CreateProcess limits the whole
    # command to 32K. Use ART's UTF-8 stdin protocol for these extras even on a cold launch.
    stdin_args = []
    if os.name == "nt":
        stdin_args, extra_args = extra_args, []
    for k, v in extra_args:
        cmd += ["-e", k, v]
    # A guest may write to stdout, even after a footer. Match this ART process's own exit line.
    exit_tag = ""
    if ENGINE == "art" and REAP_EARLY:
        exit_tag = os.urandom(16).hex()
        cmd += ["--jvm", "-Dapksim.exitTag=" + exit_tag]
    if REAP_EARLY or EXIT_MARKS:  # the process reports its exit status ahead of its teardown, and what the teardown cost
        apksim_opts = ["--jvm", "-Dapksim.exitMarks=true"] + list(apksim_opts)
    pipe = bool(pooled or stdin_args)
    cmd += list(apksim_opts) + ([pooled if isinstance(pooled, str) else "--pooled"] if pipe else []) + [app]
    # Reentrant: the signal handler runs on the main thread, and its stop() kills this process while the main thread
    # may be in kill_lock itself (the cleanup below). Other locks the handler takes: LIVE_LOCK, also reentrant.
    cid, kill_lock = [], threading.RLock()
    tool = next((os.path.basename(w) for w in cmd[:run or 0] if os.path.basename(w) in CONTAINER_TOOLS), "docker")

    def container_id():
        """The container's ID, once docker has written it (it creates the file empty, then writes the ID between
        creating the container and starting it). OSError if the file cannot be read."""
        if not cid:
            with open(cidfile) as f:
                c = f.read().strip()
            if c:
                cid.append(c)
        return cid[0] if cid else None

    def remove_container():
        try:
            c = container_id()
        except OSError as e:
            warn(f"instrument.py: could not read the container ID from {cidfile} ({e}): a container {tool} started "
                 "for this process may still be running")
            return
        if c:  # (`rm -f`: it ends a container whether it started or not; one already gone is an error, ignored)
            try:
                subprocess.run(cmd[:run] + ["rm", "-f", c], capture_output=True, timeout=60)
            except (OSError, subprocess.SubprocessError) as e:
                warn(f"instrument.py: `{tool} rm -f {c}` failed ({e}): the container may still be running")

    def kill():
        with kill_lock:
            if cidfile:
                try:
                    container_id()  # before the client ends, while its file is sure to be there
                except OSError:
                    pass
            # Then the client, so that it starts no container after the ID is read, then the container.
            try:
                if os.name == "nt":
                    p.kill()  # windows_launcher starts Java directly
                else:
                    os.killpg(p.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            if cidfile:
                remove_container()

    main = threading.current_thread() is threading.main_thread()
    with LIVE_LOCK:
        if STOPPING:
            raise RuntimeError("instrument.py is stopping: no new apksim process")
        MAIN_SPAWNING[0] = main
        try:
            # Its own process group (session), so a kill ends whatever it started too, and nothing but this script's.
            p = subprocess.Popen(cmd, stdin=subprocess.PIPE if pipe else None, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, text=True, start_new_session=True,
                                 encoding="utf-8" if os.name == "nt" else None,
                                 env=dict(os.environ, APKSIM_NO_DEFAULTS="1") if ENGINE == "art" else None)
            if SPAWN_DELAY:
                time.sleep(SPAWN_DELAY)
            LIVE[p] = kill
            ACCOUNT.spawned(p)
        finally:
            MAIN_SPAWNING[0] = False
    if main and STOPPING:  # a signal came while this thread started it: its handler left the stopping to this
        stop(STOPPING[0])
    err = []  # (chunks as they arrive: a process reaped early is still being read)
    ready = threading.Event()

    def read_err():
        for chunk in p.stderr:
            err.append(chunk)
            if chunk.startswith("[apksim] pool: ready"):
                ready.set()
                if booted:
                    booted()
        ready.set()
        if booted:
            booted()

    # (A daemon when pooled, too: a pooled process still waiting must not keep this script alive past a usage error; it
    # sees its stdin close when the script ends, and exits. apksim() joins the reader of one it handed a test.)
    reader = threading.Thread(target=read_err, daemon=bool(REAP_EARLY) or pooled)
    reader.start()

    def after_exit(timed_out):
        if cidfile and p.returncode < 0 and not timed_out:
            with kill_lock:  # the client died of a signal, not of its container's end: the container may live on
                if CLEANUP_DELAY:
                    time.sleep(CLEANUP_DELAY)
                remove_container()
        with LIVE_LOCK:
            LIVE.pop(p, None)
        if user_cidfile:
            try:
                c = container_id()
                if c:  # (beside it, then renamed over it: a run of shards leaves the last one's, whole)
                    tmp = f"{user_cidfile}.{os.getpid()}.{threading.get_ident()}"
                    with open(tmp, "w") as f:
                        f.write(c)
                    os.replace(tmp, user_cidfile)
            except OSError as e:
                warn(f"instrument.py: could not write the container ID to --cidfile {user_cidfile} ({e})")
        if cid_dir and not STOPPING:  # (a stop's kill may still read it; this script ends with it anyway)
            shutil.rmtree(cid_dir, ignore_errors=True)

    proc = argparse.Namespace(p=p, kill=kill, err=err, reader=reader, ready=ready, after_exit=after_exit,
                              pooled=pooled, exit_tag=exit_tag, stdin_args=stdin_args)
    if stdin_args and not pooled:
        hand_over(proc, stdin_args)
    return proc


def hand_over(proc, args):
    """Gives a pooled process its test: the -e pairs on its stdin as KEY NUL VALUE NUL, then closes it (an empty stdin
    ends the process: TestPool). From a thread of its own, since a process still booting reads stdin only once ready.
    One that died meanwhile is read as a process that died at start-up, as a cold one would be."""
    def write():
        try:
            proc.p.stdin.buffer.write("".join(f"{k}\0{v}\0" for k, v in args).encode("utf-8"))
            proc.p.stdin.close()
        except (OSError, ValueError):
            pass
    threading.Thread(target=write, daemon=True).start()


class Pool:
    """--prewarm on (--isolate's default): test processes started ahead, each booting what no test decides (JVM,
    framework, the APKs' classes, the runner probe) and then waiting for its test on stdin (`--pooled`,
    docs/test-pool.md). [size] wait at once: a process taken for a test is replaced at once, so the next one boots
    while that test runs, as long as tests are left for it. Each takes one test and exits."""

    def __init__(self, size, args):
        self.size, self.args, self.left = size, args, None  # left: processes still to start (None: until set_total)
        self.started, self.waiting, self.lock = 0, collections.deque(), threading.Lock()
        with self.lock:
            for _ in range(size):
                self._start()

    def _start(self, ahead=True):
        """Starts one more process, if tests are left for it: whether it did. With APKSIM_JOBS, one started [ahead] boots
        only on a slot that would leave another free for a test, and holds a place among the waiting processes of every
        run until it gets its test; one a test takes at once boots on the test's slot."""
        if self.left is not None and self.left <= 0:
            return False
        slots = slots_ahead() if ahead else []
        if slots is None:
            return False
        try:
            proc = spawn(*self.args, pooled=True, booted=slots[0].release if slots else None)
        except RuntimeError:  # stopping
            release(slots)
            return False
        proc.slots = slots
        self.waiting.append(proc)
        self.started += 1
        if self.left is not None:
            self.left -= 1
        return True

    def set_total(self, n):
        """There are [n] tests to run: so many processes in all, counting those already started."""
        with self.lock:
            self.left = n - self.started
            excess, self.left = max(0, -self.left), max(0, self.left)
        if excess:
            self.close(excess)

    def take(self):
        """A process for the next test (booting or booted), or None when the pool has none left to give."""
        with self.lock:
            if not self.waiting:
                self._start(ahead=False)
            proc = self.waiting.popleft() if self.waiting else None
            while len(self.waiting) < self.size and self._start():
                pass
        if proc:
            release(proc.slots)  # (the test's own slot covers what is left of its boot)
        return proc

    def close(self, n=None):
        """Ends [n] waiting processes (all by default) without a test: an empty stdin, and they exit."""
        with self.lock:
            if n is None:
                self.left = 0
            procs = [self.waiting.pop() for _ in range(len(self.waiting) if n is None else min(n, len(self.waiting)))]
        for proc in procs:
            hand_over(proc, [])
        for proc in procs:
            try:
                wait_cpu(proc.p, 30)
            except subprocess.TimeoutExpired:
                proc.kill()
                wait_cpu(proc.p)
            proc.reader.join(5)
            proc.after_exit(False)
            release(proc.slots)


def slots_ahead():
    """With APKSIM_JOBS, what a process booted ahead of its work needs: [a slot for its boot, released when it has booted,
    and a place among the waiting processes of every run, until it gets work]; None when there is no room now."""
    slots = []
    for gate, spare in zip(GATES, (1, 0)):
        slot = gate.try_take(spare=spare)
        if not slot:
            release(slots)
            return None
        slots.append(slot)
    return slots


def release(slots):
    for slot in slots:
        slot.release()


def apksim(app, test, extra_args, apksim_opts, pool=None, handed=()):
    """run_apksim, on a slot of the budget APKSIM_JOBS gives the machine's runs, when it is set. .waited: the seconds it
    waited for the slot, before its process started (or was handed its test)."""
    if not GATES:
        r = run_apksim(app, test, extra_args, apksim_opts, pool, handed)
        r.waited = 0.0
        return r
    asked = time.time()
    with GATES[0].take() as slot:
        waited(asked, slot.waited)
        r = run_apksim(app, test, extra_args, apksim_opts, pool, handed)
        r.waited = slot.waited
    return r


def waited(asked, seconds):
    """A slot of APKSIM_JOBS came (or was needed no longer) [seconds] after it was [asked] for (time.time())."""
    WAITED.append(seconds)
    ACCOUNT.waited(asked, asked + seconds)


def run_apksim(app, test, extra_args, apksim_opts, pool=None, handed=()):
    """Runs apksim --instrument; its output as subprocess.run's, plus .seconds: {(class, method): how long the test ran},
    .phases: {(class, method): (seconds from spawn to its start, its run, seconds from its end to the process exiting)},
    from when each test's start and end blocks arrived (the output is read as it comes), and, when --test-timeout
    killed it, .timed_out (the limit) and .threads (the JUnit threads' stacks from a thread dump taken first).
    With a [pool], [extra_args] are the pool's and [handed] (the test's -e pairs) go to one of its processes; "spawn"
    above is then the hand-over, and .pooled says so."""
    proc = pool.take() if pool else None
    if proc:
        hand_over(proc, [*proc.stdin_args, *handed])
    else:
        proc = spawn(app, test, list(extra_args) + list(handed), apksim_opts)
    p, kill, err, reader = proc.p, proc.kill, proc.err, proc.reader
    exit_code = []  # the status the process reported (apksim.exitMarks) ahead of its teardown
    lines, seconds, started, block, deps = [], {}, {}, {}, []
    marks = {}  # (class, method): [wall time its start block arrived, wall time its end block arrived]
    spawned = time.time()
    # --test-timeout: when the process started or a test last started or ended (a hung test held the run for as long
    # as the CI job allowed: 67 minutes once). Past the limit: SIGQUIT (the JVM prints every thread's stack on its
    # stdout, read below), up to 5 s for that, then the kill.
    progress, timed_out, dump, in_dump = [time.monotonic()], [], [], False
    quit_sent, dumped, done = threading.Event(), threading.Event(), threading.Event()

    def watchdog():
        while not done.wait(min(1.0, TEST_TIMEOUT / 4)):
            if time.monotonic() - progress[0] > TEST_TIMEOUT:
                timed_out.append(TEST_TIMEOUT)
                request_dump(p, quit_sent, dumped)
                kill()
                return

    dog = threading.Thread(target=watchdog, daemon=True) if TEST_TIMEOUT > 0 else None
    if dog:
        dog.start()
    for line in p.stdout:
        if quit_sent.is_set() and (in_dump or line.startswith("Full thread dump")):
            in_dump = True
            dump.append(line.rstrip("\n"))
            if line.startswith("JNI global refs"):
                in_dump = False
                dumped.set()
            continue
        if line.startswith(affected.PREFIX):
            deps.append(line)
            continue
        if line.startswith("APKSIM_EXIT: "):  # not part of the run's output
            tag = proc.exit_tag + " " if proc.exit_tag else ""
            match = re.fullmatch(r"APKSIM_EXIT: " + tag + r"(-?[0-9]{1,10})\s*", line)
            if not match or not any(re.fullmatch(r"INSTRUMENTATION_CODE: -?\d+\s*", l) for l in reversed(lines)):
                continue
            exit_code[:] = [int(match[1])]
            if REAP_EARLY and not quit_sent.is_set():
                break
            continue
        lines.append(line)
        m = re.match(r"INSTRUMENTATION_STATUS: (class|test)=(.*)", line)
        if m:
            block[m[1]] = m[2].rstrip("\n")
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            progress[0] = time.monotonic()
            t = (block.get("class"), block.get("test"))
            if line.split(": ")[1].strip() == "1":
                started[t] = time.time()
                marks[t] = [started[t], None]
            elif t in started:
                now = time.time()
                seconds[t] = now - started.pop(t)
                marks[t][1] = now
            block = {}
        elif (t := ahead_test(line)) is not None:
            progress[0] = time.monotonic()  # (the setup and the fixtures after it get --test-timeout each)
            note_ahead(marks, t)
    dumped.set()
    early = bool(exit_code) and REAP_EARLY > 0 and not timed_out
    # The process's CPU seconds and peak resident MB: set when it has been reaped (a reaped-early one's, in the background).
    cpu = [None, None]
    if not early:
        cpu[:] = wait_cpu(p), ACCOUNT.peak_mb(p)
    exited = time.time()
    ACCOUNT.ran(spawned, exited, marks, ("log", "true") in extra_args or "--prepare" in apksim_opts)  # (a fill is no test's turn either)
    done.set()
    if dog:
        dog.join()  # (a kill under way reads the cidfile: the client's end, closing its output, comes first)

    def reap():
        """Early: the result and the outputs are complete, so the slot is free; the process's teardown (class cache
        save, scratch removal) goes on here, for REAP_EARLY s at most, then the process group is killed."""
        drain = threading.Thread(target=lambda: p.stdout.read(), daemon=True)  # (a full pipe must not block its teardown)
        drain.start()
        try:
            wait_cpu(p, REAP_EARLY)
        except subprocess.TimeoutExpired:
            warn(f"instrument.py: a process still tearing down {REAP_EARLY:g} s after its result was killed")
            kill()
            wait_cpu(p)
        cpu[:] = ACCOUNT.cpu(p), ACCOUNT.peak_mb(p)
        # The launcher is gone, but a child may hold its pipes: the readers get the deadline too, then the process
        # group is killed (which closes them), then a last short wait; a reader still stuck is a daemon-less leak we
        # leave to the OS (the thread is made a daemon below), not a hang of this script.
        end = time.monotonic() + REAP_EARLY
        for t in (drain, reader):
            t.join(max(0.0, end - time.monotonic()))
        if drain.is_alive() or reader.is_alive():
            warn(f"instrument.py: a process kept its output open {REAP_EARLY:g} s after its result: its group was killed")
            kill()
            for t in (drain, reader):
                t.join(5)
        late = " | ".join(re.findall(r"^\[apksim\] (?:exit|halt) marks: (.*)$", "".join(err), re.M))
        if EXIT_MARKS and late and ("log", "true") not in extra_args:  # the listing has no test of its own
            name = "#".join(next(iter(marks), ("?", "?")))
            print(f"      exit (after the result) {name}: {late}", file=sys.stderr)
        after_exit()

    def after_exit():
        proc.after_exit(timed_out)

    if early:
        # Its status is the one it reported. A background thread, not a daemon: this script waits for it at the end
        # (REAPERS), so no process outlives the run.
        t = threading.Thread(target=reap)
        t.start()
        REAPERS.append(t)
        returncode = exit_code[0]
    else:
        reader.join()
        after_exit()
        returncode = p.returncode
    stopping = bool(STOPPING)
    if deps:
        RECORDED.append(deps)
    r = subprocess.CompletedProcess(p.args, returncode, "".join(lines), "".join(err))
    # Which registrations the suite leaked, near or at what Android allows (SystemLimits): the tests may all have passed.
    for said in re.findall(r"^\[apksim\] system limits: the app has .*\n(?:\[apksim\]   .*\n)*", r.stderr, re.M)[-2:]:
        warn(said.rstrip("\n"))
    # Only the reaper sees all of an early process's marks. Some may be in stderr already.
    r.exit_marks = "" if early else " | ".join(re.findall(r"^\[apksim\] (?:exit|halt) marks: (.*)$", r.stderr, re.M))
    r.seconds = seconds
    # Where a process's time went: spawn to the test's start block (JVM, framework, app state), and the test's end
    # block to the process exiting (listeners, shutdown, the launcher's exit).
    r.phases = {t: (m[0] - spawned, m[1] - m[0], exited - m[1]) for t, m in marks.items() if m[1] is not None}
    r.timed_out = timed_out[0] if timed_out else None
    r.threads = thread_dump_tests(dump) if dump else ""
    r.cpu = cpu  # a list of two: filled in after the fact for a process reaped early
    r.pooled = proc.pooled  # (not when the pool had none left and a cold process ran it)
    return r


def note_ahead(marks, t):
    """Keeps in [marks] the test [t] of an ahead_test line for as long as its setup lasts: a process that ends there ran
    it, and else its start is where the test itself starts. (It is the process's first: no other mark is without an end.)"""
    for gone in [k for k, m in marks.items() if m[1] is None]:
        del marks[gone]
    if t:
        marks[t] = [time.time(), None]


def request_dump(p, sent, dumped):
    if os.name != "nt":  # Windows has no SIGQUIT. Kill at the deadline without waiting for a dump.
        sent.set()
        try:
            p.send_signal(signal.SIGQUIT)
        except ProcessLookupError:
            pass
        dumped.wait(5)


def wait_cpu(p, timeout=None):
    """Waits for [p] and reaps it with os.wait4, which gives its CPU time (user + system seconds, or None when something
    else reaped it first (the watchdog's send_signal polls) or [p] is a container's client). ACCOUNT keeps that and the
    memory. Sets p.returncode as Popen.wait would, and raises subprocess.TimeoutExpired past [timeout] seconds."""
    if os.name == "nt":
        p.wait(timeout=timeout)
        return ACCOUNT.reaped(p, None)
    end = None if timeout is None else time.monotonic() + timeout
    while True:
        ACCOUNT.peek(p, end is None)
        try:
            pid, status, ru = os.wait4(p.pid, 0 if end is None else os.WNOHANG)
        except ChildProcessError:
            p.wait()
            return ACCOUNT.reaped(p, None)
        if pid:
            p.returncode = os.waitstatus_to_exitcode(status)
            return ACCOUNT.reaped(p, ru)
        if time.monotonic() >= end:
            raise subprocess.TimeoutExpired(p.args, timeout)
        time.sleep(0.02)


def interrupted(signum, frame):
    """SIGINT/SIGTERM/SIGHUP: the test processes have process groups of their own, so a Ctrl-C at the terminal no
    longer reaches them: end them (and their containers), then this script, with the signal's status. If the main
    thread was starting a process, that is left to it, once the process is in LIVE; once a stop is under way, another
    signal is ignored (the stop goes on to its exit)."""
    if IN_STOP[0]:
        return
    with LIVE_LOCK:
        STOPPING[:] = STOPPING or [signum]
        if MAIN_SPAWNING[0]:
            return
    stop(signum)


def repeat_signals():
    """Sends a signal to the main thread again until interrupted() has run. Python runs a handler on the main thread
    between two bytecodes, so one whose signal comes just before that thread blocks (in the pool's results, say) runs
    only when it wakes, which with a test that hangs is never (issue 1284). The wakeup descriptor gets the signal's
    number at once, whatever the main thread is doing, and a signal that finds the thread blocked ends the wait."""
    r, w = os.pipe()
    os.set_blocking(w, False)
    signal.set_wakeup_fd(w, warn_on_full_buffer=False)
    main = threading.main_thread().ident

    def repeat():
        signum = os.read(r, 1)[0]
        time.sleep(SIGNAL_AGAIN)
        while not STOPPING:
            signal.pthread_kill(main, signum)
            time.sleep(SIGNAL_AGAIN)

    threading.Thread(target=repeat, name="signals", daemon=True).start()


def stop(signum):
    IN_STOP[0] = True
    with LIVE_LOCK:  # (waits for a worker thread starting a process; none starts after this)
        STOPPING[:] = STOPPING or [signum]
        kills = list(LIVE.values())
    for k in kills:
        k()
    os._exit(128 + signum)


def warn(text):
    """A line on stderr without the stream's lock, which a signal handler interrupting a write would find held."""
    os.write(2, (text + "\n").encode(errors="replace"))


# The watchdogs' lines, each followed by the stuck thread's stack: FailOnTimeout's before it ends the process, and
# TestRunnerSetup.ListenerWatch's for a run listener's call that does not return (issue 115).
WATCHDOGS = ("[apksim] test still running ", "[apksim] listener call still running")
# A line inside a stack trace, after its header (an exception's or a thread's line).
FRAME = re.compile(r"\s+at |\s*\.\.\. \d+ more|\s*Caused by: |\s*Suppressed: |\s+- (locked|waiting|parking) |\t\[\.\.\.")
NESTED = re.compile(r"\s*(Caused by|Suppressed): ")
# The first line of a stack's header: a thread dump's thread, an exception (a class name, then its message or
# nothing; "Exception in thread" first when the JVM printed it), or a nested cause. The message may go on over more
# lines, up to the first frame (a VerifyError's "Exception Details:").
HEADER = re.compile(r'"[^"]*" |(Exception in thread "[^"]*" )?([A-Za-z_$][\w$]*\.)+[A-Za-z_$][\w$]*(:|\s*$)'
                    r"|\s*(Caused by|Suppressed): ")
# Lines of a stack trace kept from its top when the tail would start inside it (and of a thread in a thread dump).
STACK_LINES = 100
# How far a header's message may reach above its first frame, in lines.
HEADER_LINES = 60


def is_frame(line):
    return bool(FRAME.match(line))


def is_call(line):
    """A frame proper: a line of a stack after its header and message (not a nested cause's header)."""
    return is_frame(line) and not NESTED.match(line)


def header_start(lines, f):
    """Where the header of the stack whose frames start at [f] begins: the nearest header line above it, across its
    message's lines, else the line just above (an unknown header)."""
    for j in range(f - 1, max(f - 1 - HEADER_LINES, -1), -1):
        if HEADER.match(lines[j]):
            return j
        if is_call(lines[j]):
            break
    return max(f - 1, 0)


def stack_head(lines, i):
    """The first line of the outermost stack that line [i] belongs to: back over its frames to its header, and
    from a nested cause's header on to the stack that it is the cause of."""
    while True:
        while i > 0 and is_frame(lines[i - 1]):
            i -= 1
        h = header_start(lines, i) if i > 0 else 0
        if h == 0 or not NESTED.match(lines[h]):
            return h
        i = h


def stack_end(lines, h):
    """Past the last line of the stack that starts at header line [h]: its message, frames and nested causes."""
    j, in_header = h + 1, True
    while j < len(lines):
        if is_frame(lines[j]):
            in_header = bool(NESTED.match(lines[j]))
        elif not in_header:
            break
        j += 1
    return j


def cap_line(line, limit):
    """[line] at most about [limit] characters, its middle cut: a generated class's name can be longer than a tail."""
    if len(line) <= limit:
        return line
    nl = "\n" if line.endswith("\n") else ""
    return line[:limit * 3 // 4] + " [...] " + line[len(line) - len(nl) - limit // 4:len(line) - len(nl)] + nl


def trimmed_stack(lines, keep=STACK_LINES, chars=None):
    """A stack trace's lines (its header first) cut at the bottom to [keep] lines (and, given [chars], about that many
    characters), saying how many went: the top of a stack says what the thread is doing, the bottom is how it got
    there (the runner's frames, the same every time)."""
    # An exception's `Caused by:` and `Suppressed:` each start a stack of their own (a message, a throw site): each is
    # cut by itself, so a deep wrapper does not take the cause's header and frames with it. A header and its message
    # are kept whole, and at least one frame after them.
    starts = [i for i, line in enumerate(lines) if i > 0 and NESTED.match(line)]
    budget = chars // (len(starts) + 1) if chars else None
    out = []
    for a, b in zip([0] + starts, starts + [len(lines)]):
        seg = lines[a:b]
        n = next((k for k, line in enumerate(seg) if is_call(line)), len(seg))  # the header's lines
        size = sum(len(line) for line in seg[:n])
        stop = n
        while stop < len(seg) and (stop == n or (stop < max(keep, n + 1)
                                                 and (budget is None or size + len(seg[stop]) <= budget))):
            size += len(seg[stop])
            stop += 1
        out += seg if stop == len(seg) else seg[:stop] + [f"\t[... {len(seg) - stop} more lines of this stack]\n"]
    return "".join(out)


def stderr_tail(text, n=4000):
    """The end of a process's stderr, about n characters, from the start of a line. From the start of a watchdog's
    line when that is further back: the stuck test's stack after it can be longer than n (one caught inside a
    StackWalker was), which cut the line that says why the process ended; past 4n, the middle of the stack goes. And
    when the tail would start inside a stack trace, it starts at that stack's header instead, the stack cut at the
    bottom: cut at the top (issue 115), it began mid-frame and lost the thread or exception and the frames that showed
    what it waited on."""
    # One rule for every shape of stack: each line is first capped at n/4 characters (its middle cut), so the tail
    # always holds several whole lines, whatever follows the stack. If the first of them is part of a stack (a frame,
    # a nested cause, or a header's message line above its first frame), the tail starts at that stack's outermost
    # header (its first line, the message whole), and the stack is cut at the bottom of each of its segments
    # (trimmed_stack, to 4n characters in all), never at its top.
    limit = max(n // 4, 80)
    lines = [cap_line(line, limit) for line in text.splitlines(keepends=True)]
    text = "".join(lines)
    i = max(text.rfind(w) for w in WATCHDOGS)
    if i >= 0 and i < len(text) - n:
        t = text[text.rfind("\n", 0, i) + 1:]
        return t if len(t) <= 4 * n else t[:3 * n] + "\n\t[...]\n" + t[-n:]
    if len(text) <= n:
        return text
    start, size = len(lines), 0
    while start > 0 and size + len(lines[start - 1]) <= n:
        start -= 1
        size += len(lines[start])
    # Does the tail start inside a stack? At a frame, or above one within a header's reach (in its message).
    f = start
    while f < len(lines) and f - start < HEADER_LINES and not is_frame(lines[f]):
        f += 1
    if f == len(lines) or not is_frame(lines[f]):
        return "".join(lines[start:])
    head = stack_head(lines, f)
    if head >= start:  # the tail holds that stack's header already
        return "".join(lines[start:])
    end = stack_end(lines, head)
    if head > 0 and lines[head - 1].strip() and not is_frame(lines[head - 1]):
        head -= 1  # and the line before it, which may say what the stack is about
        # (CloseGuard's "A resource was acquired at attached stack trace but never released")
    return trimmed_stack(lines[head:end], chars=4 * n) + "".join(lines[end:])


def tail(r):
    """What a failure that this script reports for a process shows of it: the tail of its stderr (stderr_tail), and
    after a --test-timeout kill the stacks of the threads running JUnit code when it was killed, first: they are where
    the process was stuck. A stack at the end of stderr need not be (issue 115's was a CloseGuard report, printed at a
    GC, of a descriptor a listener's executeShellCommand returned and never closed: that call had long returned)."""
    t = stderr_tail(r.stderr)
    if r.threads:
        t = ("threads in JUnit code when instrument.py killed the process (from the JVM's thread dump):\n"
             + r.threads.rstrip("\n") + "\n\nthe end of the process's stderr:\n" + t)
    return t


def timeout_note(r):
    return (f"timed out after {r.timed_out:g} s: no test started or ended for that long (--test-timeout), "
            "so instrument.py killed the apksim process")


def incomplete(r, results, test=None):
    """Why a run's output does not account for its tests, or None: a run must end with INSTRUMENTATION_CODE and report
    every test it announced (numtests), or the process crashed or was killed partway and the missing tests would
    otherwise vanish from the report. [test] is the one test an isolated run was started for."""
    announced = [int(n) for n in re.findall(r"INSTRUMENTATION_STATUS: numtests=(\d+)", r.stdout)]
    if getattr(r, "timed_out", None):
        return timeout_note(r)
    if ENGINE == "art" and r.returncode and r.stdout.rstrip().endswith("INSTRUMENTATION_CODE: 0"):
        why = re.search(r"^\[apksim\] ((?:listener|JUnit Result)\b.* failed.*)", r.stderr or "", re.M)
        return "apksim instrumentation cancelled by a runner or listener failure" + (f": {why[1][:300]}" if why else "")
    if "INSTRUMENTATION_CODE: " not in r.stdout:
        return f"apksim exited ({r.returncode}) before the run finished"
    # A test that started and never ended, whatever the count says (a class-level failure, in @BeforeClass or
    # @AfterClass, adds or stands for results).
    stuck = unfinished(r.stdout)
    if stuck:
        return (f"apksim reported no end for {stuck[0][0]}#{stuck[0][1]}"
                + (f" and {len(stuck) - 1} more tests" if len(stuck) > 1 else "") + ", which started")
    # A class that failed at class level (@BeforeClass) reports one Class#null for all its tests, so with one a
    # shortfall may be no gap: one_process lists the suite to tell (shortfall).
    if announced and len(results) < max(announced) and not class_level(results):
        return f"apksim reported {len(results)} of the {max(announced)} tests it started"
    if r.returncode != 0 and not any(res[2] == "failed" for res in results):
        return f"apksim exited with {r.returncode} although no test failed"
    return None


def class_level(results):
    """Whether [results] hold a class-level failure (Class#null: initializationError, @BeforeClass), which stands for
    every test of its class."""
    return any(res[1] in (None, "null") for res in results)


def shortfall(r, results):
    """How many fewer results a run reported than the tests it announced (numtests), when a class-level failure is
    among them: then the count alone cannot tell a gap from that class's other tests, and only the suite's listing
    can (numtests gives no count per class). 0 without a class-level failure: incomplete() checks that count."""
    announced = [int(n) for n in re.findall(r"INSTRUMENTATION_STATUS: numtests=(\d+)", r.stdout)]
    if not announced or not class_level(results):
        return 0
    return max(0, max(announced) - len(results))


def parse(raw):
    """am instrument -r output -> [(class, method, status, stack)] for each finished test."""
    return parse_run(raw)[0]


def parse_run(raw):
    """am instrument -r output -> ([(class, method, status, stack)] for each finished test, (class, method) of the test
    that had started (or was being set up ahead of its class's fixtures) and not finished when the output ends, or None)."""
    return parse_all(raw)[:2]


def unfinished(raw):
    """am instrument -r output -> (class, method) of every test that started and never ended, in order: the one running
    when the output ends (parse_run's), and any the run went on from, which a later test's end would hide."""
    return parse_all(raw)[2]


def ahead_test(line):
    """(class, method) of the test whose setup ahead of its class's fixtures starts at this line (Instrument.setUpAhead),
    () where that setup is over, None for any other line."""
    if not line.startswith("INSTRUMENTATION_APKSIM_AHEAD:"):
        return None
    fields = line.split(":", 1)[1].rstrip("\r\n").removeprefix(" ").split("\t")  # (a parameter's name can end in a space)
    return tuple(affected.unescape(f) for f in fields) if len(fields) == 2 and all(fields) else ()


def parse_all(raw):
    out, block, key, running, started = [], {}, None, None, {}
    ahead = ()  # the test being set up ahead of its class's fixtures: a process that ends there ends in that test
    for line in raw.splitlines():
        m = re.match(r"INSTRUMENTATION_STATUS: (\w+)=(.*)", line)
        if m:
            key = m[1]
            block[key] = m[2]
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            code = int(line.split(": ")[1])
            if "class" in block:  # (the setup's end can be missed, after half a line of the app's)
                ahead = ()
            if code != 1:
                out.append((block.get("class"), block.get("test"), CODES.get(code, f"code {code}"), block.get("stack", "")))
                started.pop((block.get("class"), block.get("test")), None)
                running = None
            else:
                running = (block.get("class"), block.get("test"))
                started[running] = True
            block, key = {}, None
        elif line.startswith("INSTRUMENTATION_"):
            key, now = None, ahead_test(line)
            ahead = () if line.startswith("INSTRUMENTATION_CODE:") else ahead if now is None else now
        elif key:
            block[key] += "\n" + line
    if ahead:
        running = ahead
        started[ahead] = True
    return out, running, list(started)


def escape_selector(name):
    """A class or method name for -e class/notClass, with apksim's escapes: `\\,` for a comma in it (Parameterized's
    `test[0: x, y]`), `\\\\` for a backslash. Instrument.selectorParts reads them; a device's runner has no escapes."""
    return name.replace("\\", "\\\\").replace(",", "\\,")


def selectors(s):
    """-e class/notClass -> its names, split on unescaped commas and unescaped, as Instrument.selectorParts does."""
    out, part, i = [], [], 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s) and s[i + 1] in ",\\":
            part.append(s[i + 1])
            i += 1
        elif s[i] == ",":
            out.append("".join(part))
            part = []
        else:
            part.append(s[i])
        i += 1
    return out + ["".join(part)]


def narrow(args, listing, remaining, budget=100_000):
    """The -e arguments that run the first of [remaining] (of the suite's [listing], in its order): the user's own
    without `class`, plus `class` naming them. A class none of whose listed tests has a result is named whole, unless
    the user's `class` picked methods of it; otherwise its methods are named one by one. The list stops before the
    argument it becomes passes [budget] bytes, as UTF-8 and with the launcher's `-Dapksim.instrument.class=` before it
    (Linux takes at most 131,072 bytes in one argument, E2BIG past that): the rest go in later processes."""
    picked = [c.strip() for c in selectors(dict(args).get("class", "")) if c.strip()]
    left = set(remaining)
    by_class = {}
    for t in listing:
        by_class.setdefault(t[0], []).append(t)
    names = []
    for c, tests in by_class.items():
        todo = [t for t in tests if t in left]
        if len(todo) == len(tests) and (not picked or c in picked):
            names.append(escape_selector(c))
        else:
            names += [f"{escape_selector(c)}#{escape_selector(m)}" for _, m in todo]
    chunk, size = [], len(b"-Dapksim.instrument.class=")  # the one argument the launcher makes of `-e class X`
    for n in names:
        n_bytes = len(n.encode("utf-8")) + 1  # and its comma
        if chunk and size + n_bytes > budget:
            break
        chunk.append(n)
        size += n_bytes
    return [kv for kv in args if kv[0] != "class"] + [("class", ",".join(chunk))]


def one_process(a, passthrough, label=""):
    """Runs the suite in one process, and the tests it left without a result in new ones (see the module doc).
    [label] names the shard in messages and in the "(run)" entries, which must stay apart across shards."""
    results = []  # (class, method, status, stack, seconds)
    done, done_classes = set(), set()

    def record(c, m, s, st, sec=None):
        results.append((c, m, s, st, sec))
        done.add((c, m))
        if m in (None, "null"):  # a class-level failure (initializationError, @BeforeClass) stands for all its tests
            done_classes.add(c)

    def has_result(t):
        return t in done or t[0] in done_classes

    listing, remaining, args, processes, first_count = None, None, a.e, 0, None

    def list_suite(failed):
        """The suite's tests in order, from a listing process; None when that fails, with a "(listing)" entry saying
        [failed] and why."""
        nonlocal processes
        listed = apksim(a.app, a.test, a.e + [("log", "true")], passthrough)
        processes += 1
        lwhy = incomplete(listed, parse(listed.stdout))
        if lwhy:
            results.append(("(listing)", "incomplete" + label, "failed",
                            f"{failed} ({lwhy}):\n" + listed.stderr[-4000:], None))
            return None
        out = [(c, m) for c, m, _, _ in parse(listed.stdout)]
        if first_count is not None and first_count != len(out):
            print(f"the suite{label} lists {len(out)} tests, the run announced {first_count}", file=sys.stderr)
        return out

    while True:
        r = apksim(a.app, a.test, args, passthrough)
        processes += 1
        this = processes  # (a listing may run before this process's results are reported)
        got, running = parse_run(r.stdout)
        if remaining is None:
            new = [g for g in got if not has_result((g[0], g[1]))]
            counts = [int(n) for n in re.findall(r"INSTRUMENTATION_STATUS: numtests=(\d+)", r.stdout)]
            first_count = max(counts) if counts else None
        else:  # only what this process was asked for: not, say, JUnit's "No tests found matching" failure
            asked, asked_classes = set(remaining), {c for c, _ in remaining}
            new = [g for g in got if not has_result((g[0], g[1]))
                   and ((g[0], g[1]) in asked or (g[1] in (None, "null") and g[0] in asked_classes))]
        for g in new:
            record(*g, r.seconds.get((g[0], g[1])))
        why = incomplete(r, got)
        if not why and remaining is None and shortfall(r, got):
            # A class failed at class level and the count is short: do the other tests all have results?
            listing = list_suite(f"the run reported {len(got)} of the {first_count} tests it started, with a "
                                 "class-level failure, and listing the suite to account for the rest failed")
            if listing is None:
                break
            missing = [t for t in listing if not has_result(t)]
            if missing:
                why = (f"apksim reported {len(got)} of the {first_count} tests it started: {len(missing)} listed tests "
                       f"of classes that did not fail at class level have no result ({missing[0][0]}#{missing[0][1]}"
                       + (", ..." if len(missing) > 1 else "") + ")")
        out = tail(r)
        crashed = None
        if why:
            sys.stderr.write(out if out.endswith("\n") else out + "\n")
            # Each test that started and never ended fails here, not in a rerun (which could pass): the one running
            # when the process ended, and any the run went on from.
            # (by its own result: its class's @AfterClass failing after it reports Class#null, which is not its own)
            stuck = [t for t in unfinished(r.stdout)
                     if t not in done and (remaining is None or t in set(remaining))]
            for t in stuck:
                if t != running:
                    record(*t, "failed", f"apksim reported no end for this test: it started, and the run went on to "
                                         f"other tests ({why}):\n" + out)
            if running in stuck:
                finished = "INSTRUMENTATION_CODE: " in r.stdout  # an odd case: the run ended, this test did not
                record(*running, "failed", (f"timed out after {r.timed_out:g} s while this test was running: no test "
                                            "started or ended for that long (--test-timeout), so instrument.py killed "
                                            "the apksim process" if r.timed_out else
                                            f"apksim exited ({r.returncode}) while this test was running"
                                            + (f" ({why})" if finished else "")) + ":\n" + out)
            if stuck:
                crashed = running if running in stuck else stuck[-1]
            elif remaining is None or new:  # (a later process with no result: its tests' "not run" says why)
                # Between tests, at startup or at exit: nothing to put it on, but the run must still fail, as on a
                # device. One entry per such process, named apart so the XML keeps one entry per name.
                name = ("incomplete" if this == 1 else f"incomplete (process {this})") + label
                results.append(("(run)", name, "failed", why + ":\n" + out, None))
                counts = [int(n) for n in re.findall(r"INSTRUMENTATION_STATUS: numtests=(\d+)", r.stdout)]
                if remaining is None and "INSTRUMENTATION_CODE: " in r.stdout and counts and len(got) >= max(counts):
                    break  # every test has a result (it failed at exit, say): nothing to list or rerun
        if remaining is None and not why:
            break  # the usual case: every test has a result, and the suite was never listed
        if not new and not crashed:
            # This process got no further than the last one (a crash at startup, say): no new process.
            if remaining is not None:
                for c, m in remaining:
                    if not has_result((c, m)):
                        record(c, m, "failed", f"not run: the apksim process started for the {len(remaining)} tests "
                                               f"left gave none of them a result ({why or f'exit {r.returncode}'}):\n"
                                               + out)
            break
        if listing is None:
            listing = list_suite(f"after the run failed ({why}), listing the suite to run the rest failed too")
            if listing is None:
                break
        remaining = [t for t in listing if not has_result(t)]
        if not remaining:
            break
        args = narrow(a.e, listing, remaining)
        if why:
            at = f" while {crashed[0]}#{crashed[1]} was running" if crashed else ""
            ended = f"timed out after {r.timed_out:g} s" if r.timed_out else f"exited ({r.returncode})"
            print(f"apksim {ended}{label}{at}: {len(listing) - len(remaining)} of {len(listing)} tests have "
                  f"results, running the {len(remaining)} left in a new process", file=sys.stderr)
    if processes > 1:
        print(f"{processes} apksim processes{label}, one of them listing the suite", file=sys.stderr)
    return results


def bundle_folder(c, m):
    """A test's bundle folder under DIR, as apksim's Bundles.folder names it: <class>/<method>-<8 hex of SHA-256>."""
    method = None if m in (None, "null") else m
    safe = re.sub(r"[^A-Za-z0-9._-]", "_", method or "class")[:60]
    h = hashlib.sha256(f"{c}#{method or ''}".encode()).hexdigest()[:8]
    return os.path.join(c, f"{safe}-{h}")


def valid_output_class(c):
    """TestFiles and TestBundles require one ordinary child of the output root."""
    return bool(c and c.strip() and not c.endswith((".", " ")) and not any(ch in c for ch in "/\\:\0"))


def bundle_path(root, c, m):
    """An ART runner can supply its own class name, including in the last status before a crash.
    Apply the same boundary as TestBundles before recovery, indexing or retry cleanup."""
    if ENGINE == "art":
        if not valid_output_class(c):
            return None
        parent = os.path.join(root, c)
        if output_link(root) or output_link(parent):
            return None
    path = os.path.join(root, bundle_folder(c, m))
    if ENGINE == "art" and os.path.lexists(path):
        if output_link(path) or not os.path.isdir(path):
            return None
        with os.scandir(path) as entries:
            # On Windows DirEntry.stat() reports zero links even for a regular file.
            if any(not entry.is_file(follow_symlinks=False) or not single_file(os.lstat(entry.path)) for entry in entries):
                return None
    return path


def died(st):
    """A failure this script reported, not the test: the process ended without the test's result (see one_process)."""
    return st.startswith(("apksim ", "not run:", "timed out "))


OUTPUT_RECEIPT = ".apksim-instrument"
OUTPUT_LOCK = ".apksim-instrument.lock"
COVERAGE_FILE = r"(cov-\d+-[0-9a-f]+|universe-[0-9a-f]{16})\.cov"


def output_link(path):
    if os.name != "nt":
        return os.path.islink(path)
    try:
        return bool(os.lstat(path).st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT)
    except FileNotFoundError:
        return False
    except OSError:
        return True  # cannot verify this path


@contextlib.contextmanager
def output_directory(name, parent=None, lock=False):
    """Keep an open directory for the whole visit. Windows lacks dir_fd: pin the directory against
    rename/deletion while using its path. Denying write sharing on the directory would also prevent
    publication by rename. Instead create a lock file exclusively, deleted on close even after a crash."""
    if os.name == "nt":
        path = os.path.join(parent, name) if parent else os.path.abspath(name)
        # FILE_LIST_DIRECTORY makes the share restrictions apply. Share reads and writes but not delete.
        flags = 0x02000000 | 0x00200000  # FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT
        handle = _winapi.CreateFile(path, 1, 3, 0, _winapi.OPEN_EXISTING, flags, 0)
        try:
            if output_link(path) or not os.path.isdir(path):
                raise ValueError(f"expected an ordinary directory: {path}")
            if lock:
                with open(os.path.join(path, OUTPUT_LOCK), "xb",
                          opener=lambda p, flags: os.open(p, flags | os.O_TEMPORARY)):
                    yield path
            else:
                yield path
        finally:
            _winapi.CloseHandle(handle)
    else:
        fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
        try:
            if lock:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            yield fd
        finally:
            os.close(fd)


def output_stat(folder):
    return os.lstat(folder) if os.name == "nt" else os.fstat(folder)


def output_names(folder):
    return [n for n in os.listdir(folder) if os.name != "nt" or n != OUTPUT_LOCK]


def output_op(op, parent, name, *args):
    if os.name == "nt":
        path = os.path.join(parent, name)
        if output_link(path):
            raise ValueError(f"unexpected reparse point: {path}")
        return op(path, *args)
    return op(name, *args, dir_fd=parent)


def output_rename(parent, old, new):
    if os.name == "nt":
        os.rename(os.path.join(parent, old), os.path.join(parent, new))
    else:
        os.rename(old, new, src_dir_fd=parent, dst_dir_fd=parent)


def output_reader(parent, name):
    if os.name == "nt":
        handle = _winapi.CreateFile(os.path.join(parent, name), _winapi.GENERIC_READ, 1, 0,
                                    _winapi.OPEN_EXISTING, 0x00200000, 0)  # FILE_FLAG_OPEN_REPARSE_POINT
        try:
            fd = msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY)
        except OSError:
            _winapi.CloseHandle(handle)
            raise
    else:
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    return os.fdopen(fd, "rb")


def output_entry(kinds, path, name, info, tests):
    """Only generated names, and at completion only for tests that ran. Never adopt links or special files."""
    if stat.S_ISDIR(info.st_mode):
        if not path:
            return "coverage" not in kinds and (tests is None or name in tests)
        if len(path) != 1 or "bundles" not in kinds:
            return False
        stem = name
    elif not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        return False
    elif not path:
        if "coverage" in kinds:
            return name in ("index.html", "jacoco.xml", "lcov.info", "coverage.json") or re.fullmatch(COVERAGE_FILE, name)
        return "bundles" in kinds and name in ("index.html", "index.json")
    elif len(path) == 2:
        return name in INDEX_KEYS or name == "worker.txt"
    else:
        movie = re.fullmatch(r"(.*)\.(avi|mp4|json|mp4\.part|mp4\.tmp)", name)
        if "recordings" not in kinds or not movie:
            return False
        stem = movie[1]
    return re.fullmatch(r"[A-Za-z0-9._-]{0,60}-[0-9a-f]{8}", stem) and (tests is None or stem in tests[path[0]])


def output_tree(fd, kinds, tests=None, previous=None, retained=None):
    """Inventory a dedicated output folder, at most class/bundle/file deep.
    During removal use the open parent, rechecking each entry against the inventory, never a path from disk.
    Retain the identities of class folders left for Finder so they qualify at completion even on a filtered run."""
    entries = {}
    if retained is None:
        retained = {}

    def visit(parent, path):
        keep = False
        for name in sorted(os.listdir(parent) if path else output_names(parent)):
            if not path and name == OUTPUT_RECEIPT:
                continue
            key = path + (name,)
            s = output_op(os.lstat, parent, name)
            if name == ".DS_Store":
                # Bundles.capture empties the test folder itself, even if we leave a file there.
                if len(path) >= 2 or not stat.S_ISREG(s.st_mode) or s.st_nlink != 1:
                    raise ValueError(f"cannot safely preserve {os.path.join(*key)!r}")
                keep = True
                continue
            # CoverageDump.put can die before rename. These never enter a report or our deletion inventory.
            if not path and "coverage" in kinds and stat.S_ISREG(s.st_mode) and s.st_nlink == 1 and re.fullmatch(
                    COVERAGE_FILE + r"\.\d+-[0-9a-f]+\.tmp", name):
                continue
            directory = stat.S_ISDIR(s.st_mode)
            identity = (s.st_dev, s.st_ino, s.st_mode)
            if not directory:  # the children account for directory changes, except Finder's own file
                identity += (s.st_size, s.st_mtime_ns, s.st_ctime_ns)
            valid = retained.get(key) == identity or output_entry(kinds, path, name, s, tests)
            if not valid or (previous is not None and previous.get(key) != identity):
                raise ValueError(f"unexpected or changed entry {os.path.join(*key)!r}")
            if previous is None:
                entries[key] = identity
            if directory:
                with output_directory(name, parent) as child:
                    if visit(child, key) and previous is not None:
                        retained[key] = identity
                        continue
            if previous is not None:
                output_op(os.rmdir if directory else os.unlink, parent, name)
        return keep

    visit(fd, ())
    root = output_stat(fd)
    # Compare identities and timestamps without rereading every movie or storing any paths in the receipt.
    fingerprint = (root.st_dev, root.st_ino, sorted(kinds), entries)
    return entries, hashlib.sha256(repr(fingerprint).encode()).digest()


def prepare_outputs(a, stack, error):
    """Check every local output before clearing any. A receipt is a fingerprint, never a list of paths to delete."""
    folders = {}
    for kind, remote, local in (("bundles", a.bundles, a.bundles_local), ("recordings", a.record_dir, a.record_local),
                                ("coverage", a.coverage, a.coverage_local)):
        if remote:
            folder = os.path.abspath(remote) if os.name == "nt" else (local or remote).rstrip("/") or "/"
            if output_link(folder) or output_link(os.path.normpath(folder)):
                error(f"{folder}: use an empty output directory, not a symlink")
            folders.setdefault(os.path.realpath(folder), set()).add(kind)

    if os.name == "nt":
        # The XML and bundle index link to movies and bundles by relative path.
        linked = [os.path.abspath(p) for p in (a.xml, a.bundles, a.record_dir) if p]
        if len({os.path.normcase(os.path.splitdrive(p)[0]) for p in linked}) > 1:
            error("--xml, --bundles and --record-dir must be on the same drive")
    for folder, kinds in folders.items():
        if "coverage" in kinds and len(kinds) > 1:
            error("--coverage needs its own directory")
        if any(folder != other and os.path.normcase(os.path.splitdrive(folder)[0]) == os.path.normcase(os.path.splitdrive(other)[0])
               and os.path.commonpath([folder, other]) == folder for other in folders):
            error("output directories cannot be nested")

    outputs, stale = {}, {}
    try:
        for folder, kinds in folders.items():
            os.makedirs(folder, exist_ok=True)
            fd = stack.enter_context(output_directory(folder, lock=True))
            outputs[folder] = fd, kinds, {}
            names = output_names(fd)
            if names == [".DS_Store"]:
                output_tree(fd, kinds)
            elif names:
                if OUTPUT_RECEIPT not in names:
                    raise ValueError("no record of a completed run")
                receipt = output_op(os.lstat, fd, OUTPUT_RECEIPT)
                if not stat.S_ISREG(receipt.st_mode) or receipt.st_nlink != 1 or receipt.st_size != 32:
                    raise ValueError("invalid output receipt")
                stale[folder], digest = output_tree(fd, kinds)
                with output_reader(fd, OUTPUT_RECEIPT) as f:
                    if f.read(33) != digest:
                        raise ValueError("output changed since the previous run")

        for folder, entries in stale.items():
            fd, kinds, retained = outputs[folder]
            output_op(os.unlink, fd, OUTPUT_RECEIPT)
            output_tree(fd, kinds, previous=entries, retained=retained)
    except (OSError, ValueError) as e:
        error(f"cannot reuse {folder}: {e}. Choose a new, empty output directory")
    return outputs


def finish_outputs(outputs, results):
    """Only a completed run (including failed tests) makes its unchanged outputs reusable."""
    if not outputs:
        return
    tests = collections.defaultdict(set)
    for c, m, *_ in results:
        if c:
            tests[c].add(os.path.basename(bundle_folder(c, m)))
    for folder, (fd, kinds, retained) in outputs.items():
        try:
            entries, digest = output_tree(fd, kinds, tests, retained=retained)
            if entries or output_names(fd):  # even if all that remains is an unfinished coverage write
                flags = os.O_CREAT | os.O_EXCL | os.O_WRONLY | getattr(os, "O_BINARY", 0)
                with os.fdopen(output_op(os.open, fd, OUTPUT_RECEIPT, flags, 0o600), "wb") as f:
                    f.write(digest)
        except (OSError, ValueError) as e:
            print(f"cannot mark {folder} for reuse: {e}. Choose a new directory next time", file=sys.stderr)


@contextlib.contextmanager
def output_class(root, c):
    if not valid_output_class(c):
        raise ValueError("invalid output class")
    root = os.path.abspath(root) if os.name == "nt" else os.fspath(root).rstrip("/") or "/"
    with output_directory(root) as fd, output_directory(c, fd) as child:
        yield child


def single_file(info):
    return (stat.S_ISREG(info.st_mode) and info.st_nlink == 1
            and not (os.name == "nt" and info.st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT))


def owned_file(parent, name):
    try:
        return single_file(output_op(os.lstat, parent, name))
    except FileNotFoundError:
        return False


def retry_files(bundle):
    """Only remove ordinary files written by the runner, as when reusing a completed output directory."""
    names = os.listdir(bundle)
    if any((name not in INDEX_KEYS and name != "worker.txt") or not owned_file(bundle, name) for name in names):
        raise ValueError("unexpected file in retry bundle")
    return names


def captured(bundle, names):
    # TestBundles appends this only after writing the redacted report. A crash may truncate either write.
    if "failure.txt" not in names:
        return False
    marker = b"\n  capture complete\n"
    with output_reader(bundle, "failure.txt") as f:
        size = os.fstat(f.fileno()).st_size
        f.seek(max(0, size - len(marker)))
        return f.read(len(marker)) == marker


def finish_art_bundle(parent, stem, test, failed):
    """Restore the previous capture if this retry failed to write one. Called before the next retry or the report."""
    previous = RETRY_BUNDLES.get(test)
    if previous is None:
        return False
    saved, identity = previous
    restore = False
    with output_directory(saved, parent) as bundle:
        if not os.path.samestat(output_stat(bundle), identity):
            raise ValueError("retry bundle changed")
        names = retry_files(bundle)
        if failed:
            try:
                with output_directory(stem, parent) as current:
                    files = retry_files(current)
                    restore = not captured(current, files)
                    if restore:
                        for name in files:
                            output_op(os.unlink, current, name)
                if restore:
                    output_op(os.rmdir, parent, stem)
            except FileNotFoundError:
                restore = True
        if not restore:
            for name in names:
                output_op(os.unlink, bundle, name)
    if restore:
        output_rename(parent, saved, stem)
    else:
        output_op(os.rmdir, parent, saved)
    del RETRY_BUNDLES[test]
    return restore


def prepare_art_retry(a, c, m):
    """Keep the last bundle until a replacement or a pass. TestMovies uses CREATE_NEW, so remove the
    previous movie first, even for a retry that shows no frames or passes with --record all."""
    if not valid_output_class(c):
        return
    stem = os.path.basename(bundle_folder(c, m))
    if a.record:
        STALE_RECORDINGS.discard((c, m))
        try:
            with output_class(a.record_local or a.record_dir, c) as parent:
                for name in (stem + ".avi", stem + ".json"):
                    if owned_file(parent, name):
                        output_op(os.unlink, parent, name)
        except FileNotFoundError:
            pass
        except (OSError, ValueError) as e:
            STALE_RECORDINGS.add((c, m))
            warn(f"could not clear recording for {c}#{m}: {e}")
    if a.bundles:
        try:
            with output_class(a.bundles_local or a.bundles, c) as parent:
                finish_art_bundle(parent, stem, (c, m), True)
                with output_directory(stem, parent) as bundle:
                    retry_files(bundle)
                    saved = stem + ".retry-" + os.urandom(8).hex()
                    identity = output_stat(bundle)
                output_rename(parent, stem, saved)
                RETRY_BUNDLES[c, m] = saved, identity
        except FileNotFoundError:
            pass
        except (OSError, ValueError) as e:
            warn(f"could not save bundle for {c}#{m}: {e}")


def collect_recordings(local, results):
    """{(class, method): path} of the movies this run kept."""
    out = {}
    extensions = (".avi",) if ENGINE == "art" else (".mp4", ".avi")
    for c, m, *_ in results:
        if (c, m) in STALE_RECORDINGS:
            continue
        try:
            with output_class(local, c) as parent:
                stem = os.path.basename(bundle_folder(c, m))
                for ext in extensions:
                    if owned_file(parent, stem + ext):
                        out[(c, m)] = os.path.join(local, c, stem + ext)
                        break
        except (OSError, ValueError):
            continue
    return out


def recording_start(movie):
    """The wall-clock start (epoch ms) of a movie from its sidecar .json, or None."""
    try:
        folder, name = os.path.split(movie)
        root, c = os.path.split(folder)
        name = os.path.splitext(name)[0] + ".json"
        with output_class(root, c) as parent:
            if not owned_file(parent, name):
                return None
            with output_reader(parent, name) as fh:
                if single_file(os.fstat(fh.fileno())):
                    return int(json.load(fh)["start_epoch_ms"])
    except (OSError, ValueError, KeyError, TypeError, OverflowError, RecursionError):
        return None


def java_regex(rx):
    """A --bundles-redact pattern (Java's syntax, which apksim compiles) for Python's re: Java's \\Q...\\E quoting
    becomes re.escape. Other syntax must be what both read; redactions() checks that before the run starts."""
    return re.sub(r"\\Q(.*?)(?:\\E|$)", lambda m: re.escape(m[1]), rx, flags=re.S)


def redactions(passthrough):
    """apksim's --bundles-redact REGEX options (after --): applied here too, to what this script writes (process.txt,
    a fallback failure.txt, index.html). Raises ValueError, before any test runs, for one Python's re cannot read."""
    out = []
    for i, o in enumerate(passthrough[:-1]):
        if o == "--bundles-redact":
            try:
                out.append(re.compile(java_regex(passthrough[i + 1])))
            except re.error as e:
                raise ValueError(f"--bundles-redact {passthrough[i + 1]!r}: {e}. instrument.py applies it with Python's "
                                 f"re as well as apksim with Java's Pattern: use syntax both read (\\Q...\\E is fine)")
    return out


def redact_text(text, redact):
    for r in redact:
        text = r.sub("[redacted]", text)
    return text


def collect_bundles(local, results, redact=()):
    """{(class, method): bundle folder} for the results that have one; writes the notes for tests whose process died
    (redacted as apksim redacts its own text files)."""
    def clean(text):
        return redact_text(text, redact)
    found = {}
    for c, m, s, st, _ in results:
        if c in ("(run)", "(listing)"):
            continue
        restored = False
        if (c, m) in RETRY_BUNDLES:
            try:
                with output_class(local, c) as parent:
                    restored = finish_art_bundle(parent, os.path.basename(bundle_folder(c, m)), (c, m), s == "failed")
            except (OSError, ValueError) as e:
                warn(f"could not finish retry bundle for {c}#{m}: {e}")
        path = bundle_path(local, c, m)
        if path is None:
            continue
        if s == "failed" and (restored or died(st or "")):
            os.makedirs(path, exist_ok=True)
            with open(os.path.join(path, "process.txt"), "w", encoding="utf-8") as f:
                if restored:
                    f.write(clean("The retry left no complete capture. The saved bundle is from an earlier attempt.\n\n"))
                f.write(clean(st or ""))
            if not os.path.exists(os.path.join(path, "failure.txt")):
                with open(os.path.join(path, "failure.txt"), "w", encoding="utf-8") as f:
                    f.write(clean(f"test: {c}#{m}\nstatus: failed\ncaptured by: instrument.py (the process gave no result "
                                  f"for this test)\n\n{st}\n"))
        if os.path.isdir(path):
            found[(c, m)] = path
    return found


def index_path(path, local):
    # The index can be uploaded and its paths used as URLs by bundle-index.py.
    return os.path.relpath(path, local).replace(os.sep, "/")


def write_index(local, results, bundles, redact=()):
    """DIR/index.html: one card per bundle (screen, the failure's first lines, the files), in one self-contained page.
    The previews are redacted as the bundles' own text files are: the page is uploaded with them."""
    cards = []
    for c, m, s, st, _ in results:
        path = bundles.get((c, m))
        if not path:
            continue
        rel = index_path(path, local)
        files = sorted(os.listdir(path))
        captured = ""
        try:
            with open(os.path.join(path, "failure.txt"), encoding="utf-8") as f:
                captured = next((line[len("captured by: "):].strip() for line in f if line.startswith("captured by: ")), "")
        except OSError:
            pass
        first = redact_text(next((line for line in (st or "").splitlines() if line.strip()), s), redact)
        img = (f'<a href="{html.escape(rel)}/screen.png"><img loading="lazy" src="{html.escape(rel)}/screen.png" alt=""></a>'
               if "screen.png" in files else '<div class="noshot">no screen</div>')
        links = " ".join(f'<a href="{html.escape(rel)}/{html.escape(n)}">{html.escape(n)}</a>' for n in files if n != "screen.png")
        cards.append(f'<article class="{html.escape(s)}">{img}<div><h2>{html.escape(c.rsplit(".", 1)[-1])}'
                     f'<span>#{html.escape(m or "")}</span></h2><p class="cls">{html.escape(c)}</p>'
                     f'<p class="why">{html.escape(first[:300])}</p><p class="meta">{html.escape(s)}'
                     f'{" · " + html.escape(captured) if captured else ""}</p><p class="files">{links}</p></div></article>')
    failed = sum(1 for r in results if r[2] == "failed")
    page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Failure bundles</title><style>
:root{{--bg:#fafafa;--card:#fff;--fg:#1d1d1f;--dim:#6e6e73;--line:#e3e3e6;--bad:#c0392b;--ok:#2e7d32}}
@media (prefers-color-scheme: dark){{:root{{--bg:#151517;--card:#1f1f22;--fg:#ececee;--dim:#9a9aa0;--line:#333338;--bad:#ff6b5e;--ok:#7ccf83}}}}
body{{margin:0;padding:24px 16px;background:var(--bg);color:var(--fg);font:14px/1.45 -apple-system,system-ui,sans-serif}}
main{{max-width:1100px;margin:0 auto}} h1{{font-size:20px;margin:0 0 4px}} .sum{{color:var(--dim);margin:0 0 20px}}
article{{display:flex;gap:16px;background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px;margin:0 0 12px}}
article img,.noshot{{width:120px;flex:none;border-radius:6px;border:1px solid var(--line)}}
.noshot{{height:200px;display:flex;align-items:center;justify-content:center;color:var(--dim);font-size:12px}}
article>div{{min-width:0}} h2{{font-size:16px;margin:0}} h2 span{{color:var(--dim);font-weight:500}}
.cls,.meta{{color:var(--dim);margin:2px 0;font-size:12px;overflow-wrap:anywhere}}
.why{{font-family:ui-monospace,Menlo,monospace;font-size:12px;color:var(--bad);margin:8px 0;overflow-wrap:anywhere}}
.passed .why{{color:var(--ok)}} .files a{{margin-right:10px;color:inherit}}
@media (max-width:560px){{article{{flex-direction:column}} article img,.noshot{{width:100%;max-width:240px}}}}
</style></head><body><main><h1>Failure bundles</h1>
<p class="sum">{len(results)} tests, {failed} failed, {len(cards)} with a bundle</p>
{"".join(cards) or "<p>No bundles.</p>"}</main></body></html>
"""
    with open(os.path.join(local, "index.html"), "w", encoding="utf-8") as f:
        f.write(page)


INDEX_KEYS = {"screen.png": "screen", "nodes.txt": "ui_tree", "windows.txt": "windows", "logcat.txt": "log",
              "threads.txt": "threads", "looper.txt": "looper", "failure.txt": "failure", "process.txt": "process",
              "repro.sh": "repro"}
INDEX_WANTED = ("screen", "ui_tree", "log", "threads", "failure")  # what a full bundle of a test that failed holds


def failure_kind(status, st):
    """How a test ended, for the index: assertion (the test failed), process-died (apksim's process ended without its
    result), timeout (--test-timeout or the test's own watchdog ended it), not-run (its process died before it started)."""
    if status != "failed":
        return status
    st = st or ""
    if st.startswith("timed out "):
        return "timeout"
    if st.startswith("not run:"):
        return "not-run"
    return "process-died" if died(st) else "assertion"


def write_index_json(local, results, bundles, recordings, shard, redact=()):
    """DIR/index.json (docs/ci-bundles.md): one entry per failed test and per test with a bundle, keyed by test, shard
    and attempt, with a link (a path relative to DIR) to each piece of evidence that exists and the names of the
    wanted pieces that do not (a crashed process leaves less than a failed assertion). Written whole, then renamed."""
    tests = []
    for c, m, s, st, sec in results:
        path = bundles.get((c, m))
        if not path and s != "failed":
            continue
        files = {}
        if path:
            for n in sorted(os.listdir(path)):
                if n in INDEX_KEYS:
                    files[INDEX_KEYS[n]] = index_path(os.path.join(path, n), local)
        movie = recordings.get((c, m))
        if movie:
            files["recording"] = index_path(movie, local)
        tried = RETRIED.get((c, m))
        missing = [k for k in INDEX_WANTED if k not in files] if s == "failed" else []
        first = next((line for line in (st or "").splitlines() if line.strip()), "")
        tests.append({"test": f"{c}#{m}" if m else c, "class": c, "method": m, "shard": shard,
                      "attempt": tried[0] + 1 if tried else 1, "status": s, "kind": failure_kind(s, st),
                      "message": redact_text(first, redact)[:300],
                      "bundle": index_path(path, local) if path else None, "files": files,
                      "partial": bool(missing), "missing": missing})
    doc = {"schema": "apksim.bundle-index/1", "shard": shard, "tests": tests,
           "totals": {"tests": len(results), "failed": sum(1 for r in results if r[2] == "failed"), "indexed": len(tests)}}
    tmp = os.path.join(local, "index.json.tmp")
    with open(tmp, "w") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    os.replace(tmp, os.path.join(local, "index.json"))


DROPPED_CLASS_ERRORS = set()  # classes whose listed initializationError was left out
IGNORED = set()  # --isolate: (class, method) the listing reported @Ignore'd, which then get no process


def listing_args(a):
    """The -e arguments a listing runs with. Under --isolate or --workers (without --run-ignored) apksim is also asked to report
    @Ignore'd tests as ignored (`-e apksimListIgnored true`), so that they need no process; a runtime that does not know
    the argument lists them as passed, and they run as before."""
    extra = [("apksimListIgnored", "true")] if (a.isolate or a.workers) and not a.run_ignored else []
    return a.e + [("log", "true")] + extra


def note_ignored(a, listed):
    """Remembers the tests an --isolate or --workers listing reported ignored (see listing_args)."""
    if (a.isolate or a.workers) and not a.run_ignored:
        IGNORED.update((c, m) for c, m, s, _ in listed if s == "ignored")


NO_MATCH = "org.junit.runner.manipulation.Filter"  # the class of JUnit's "No tests found matching" error


SAID_NO_MATCH = set()  # selections already reported as matching no test


def selection(a):
    """The -e arguments that select tests, as they were given."""
    keys = ("class", "notClass", "package", "notPackage", "annotation", "notAnnotation")
    return " ".join(f"-e {k} {v}" for k, v in a.e if k in keys)


def say_no_match(a):
    what = selection(a)
    if what and what not in SAID_NO_MATCH:
        SAID_NO_MATCH.add(what)
        print(f"no test matches {what}", file=sys.stderr)


def drop_class_errors(a, tests):
    """As AndroidTestOrchestrator: its runner side drops a listed `initializationError` (JUnitValidator), so such a class
    (a Parameterized one with no parameters) is never run or reported. --keep-class-errors keeps them."""
    if a.keep_class_errors:
        return tests
    dropped = sorted({c for c, m in tests if m == "initializationError"})
    # (apksim's "No tests found" for a -e class that matched nothing is no class's error: a run of it alone still fails)
    DROPPED_CLASS_ERRORS.update(c for c in dropped if c != NO_MATCH)
    for c in dropped:
        if c == NO_MATCH:
            say_no_match(a)
            continue
        print(f"leaving out {c}#initializationError, as the orchestrator does (--keep-class-errors keeps it)", file=sys.stderr)
    return [t for t in tests if t[1] != "initializationError"]


UNMATCHED = "java.lang.Exception: No test matches -e class "  # Instrument.Unmatched's stack
MISSING = {}  # {(class, method): that stack}: the names of -e class that a listing reported as matching no test


def listed_tests(listed):
    """[listed] (parse of a listing) without the entries for names of -e class that match no test: those are no tests to
    run, and are kept for unmatched_once to report."""
    MISSING.update(((c, m), st) for c, m, _, st in listed if st.startswith(UNMATCHED))
    return [t for t in listed if not t[3].startswith(UNMATCHED)]


def unmatched_once(results):
    """[results] with each name of -e class that matches no test failed once: every hash shard's process reports it, and
    a run whose tests came from a listing (--isolate, --workers, ...) has it from the listing alone."""
    out, seen = [], set()
    for r in results:
        if (r[3] or "").startswith(UNMATCHED):
            if r[:2] in seen:
                continue
            seen.add(r[:2])
        out.append(r)
    return out + [(*t, "failed", st, None) for t, st in MISSING.items() if t not in seen]


def class_names(e):
    """The names of -e class among the -e pairs [e], as Instrument.java reads them, each once."""
    return list(dict.fromkeys(x.strip() for x in selectors(dict(e).get("class") or "") if x.strip()))


def left_to_suites(e, results):
    """For a suite of --suites: ([results], the names of -e class it matched no test of). Another suite may match those, so
    their failures are left to the run of them all (suites.nowhere), unless this one matched none of its names. A name
    instrument.py made itself (a unit's, a rerun's) is no other suite's: its failure stays, the test did not run."""
    given, names, rest = class_names(e), [], []
    for r in results:
        name = r[3][len(UNMATCHED):].splitlines()[0] if (r[3] or "").startswith(UNMATCHED) else None
        if name in given:
            names.append(name)
        else:
            rest.append(r)
    return (rest if set(given) - set(names) else results), names


def list_suite(a, passthrough):
    """The suite as a.e names it, listed by apksim (`-e log true`): [(class, method)], or exits if it cannot be listed."""
    listed = list_process(a, passthrough)
    why = incomplete(listed, parse(listed.stdout))
    if why:
        sys.stderr.write(listed.stderr[-4000:])
        sys.exit(f"listing the suite failed: {why}")
    note_ignored(a, parse(listed.stdout))
    return drop_class_errors(a, [(c, m) for c, m, _, _ in listed_tests(parse(listed.stdout))])


def run_tests(a, passthrough, listing, tests, label=""):
    """Runs exactly [tests] (of the suite's [listing]) as one process does (one_process), naming them with -e class
    (narrow: whole classes where it can), in as many processes one after another as the argument's length limit needs."""
    remaining, results, part = list(tests), [], 0
    while remaining:
        args = narrow(a.e, listing, remaining)
        names = selectors(dict(args)["class"])
        covered = {t for t in remaining if t[0] in names or f"{t[0]}#{t[1]}" in names}
        remaining = [t for t in remaining if t not in covered]
        part += 1
        sa = argparse.Namespace(**vars(a))
        sa.e = args
        results += one_process(sa, passthrough, label + (f" (part {part})" if part > 1 or remaining else ""))
    return results


def isolated_args(a):
    """The -e arguments every --isolate process gets, before the one naming its test."""
    return [kv for kv in a.e if kv[0] not in ("class", "package")]


def plan_units(tests, timings, size, seconds, alone):
    """[tests] (in the suite's order) as the lists of tests each process runs: every test by itself with [size] < 2 or
    when its class matches one of [alone] (compiled regexes), else runs of a class's tests in order, a run ending at
    [size] tests or, given [seconds], before the measured times in it ([timings]; a test without one counts as the
    median) would pass that; a test longer than that by itself is a run of one."""
    known = sorted(timings.values())
    default = known[len(known) // 2] if known else 1.0
    units, by_class = [], {}
    for t in tests:
        if size < 2 or any(rx.search(t[0] or "") for rx in alone):
            units.append([t])
            continue
        cost = timings.get(t, default)
        cur = by_class.get(t[0])
        if cur is None or len(cur[0]) >= size or (seconds and cur[1] + cost > seconds):
            cur = by_class[t[0]] = [[], 0.0]
            units.append(cur[0])
        cur[0].append(t)
        cur[1] += cost
    return units


def balance_units(units, timings, shards):
    """[units] (lists of tests, each run in one process) in [shards] lists of nearly equal measured time: longest
    first, each to the shard with the least so far (a test without a time counts as the median). Whole units only, so
    a class's group stays on one machine; each shard keeps its units in the order given. (lists, predicted seconds)."""
    known = sorted(timings.values())
    default = known[len(known) // 2] if known else 1.0
    cost = [max(sum(timings.get(t, default) if timings else 1.0 for t in u), 0.001) for u in units]
    lists, totals = [[] for _ in range(shards)], [0.0] * shards
    place = []
    for n in sorted(range(len(units)), key=lambda n: (-cost[n], n)):
        i = min(range(shards), key=lambda k: (totals[k], k))
        place.append((n, i))
        totals[i] += cost[n]
    for n, i in sorted(place):
        lists[i].append(units[n])
    return lists, totals


def order_units(units, timings, order):
    """[units] in the order their processes start (--order), by each one's measured time in all."""
    if order == "suite":
        return units
    known = sorted(timings.values())
    default = known[len(known) // 2] if known else 1.0
    ordered = sorted(units, key=lambda u: -sum(timings.get(t, default) for t in u))  # (stable: ties in suite order)
    if order == "longest-first":
        return ordered
    out, lo, hi = [], 0, len(ordered) - 1
    while lo <= hi:
        out.append(ordered[lo]); lo += 1
        if lo <= hi:
            out.append(ordered[hi]); hi -= 1
    return out


def unit_results(unit, r, elapsed):
    """The result of each test of [unit] (the tests one process was started for), from that process's output: its own,
    else its class's class-level failure, else a failure saying the process gave it none (the test running when it
    ended named as such). (class, method, status, stack, seconds)."""
    got, running = parse_run(r.stdout)
    why = incomplete(r, got)
    if len(unit) == 1:  # a process of its own: its first result is the test's, and its time the process's
        t = unit[0]
        if not got or why:
            return [(t[0], t[1], "failed", (why or "apksim exited without a result") + ":\n" + tail(r), elapsed)]
        c, m, s, st = got[0]
        return [(c, m, s, st, elapsed)]
    by_test = {(c, m): (s, st) for c, m, s, st in got}
    class_level = {c: (s, st) for c, m, s, st in got if m in (None, "null")}
    stuck = set(unfinished(r.stdout))
    out, text, blamed, stood_in = [], None, False, set()
    for t in unit:
        sec = r.seconds.get(t, 0.0)
        if t in by_test and not (t in stuck and why):
            out.append((t[0], t[1], *by_test[t], sec))
        elif t[0] in class_level:
            out.append((t[0], t[1], *class_level[t[0]], sec))
            stood_in.add(t[0])
        else:
            blamed = True
            text = text or tail(r)
            if t in stuck:
                head = (f"timed out after {r.timed_out:g} s while this test was running: no test started or ended for "
                        "that long (--test-timeout), so instrument.py killed the apksim process" if r.timed_out and t == running
                        else f"apksim exited ({r.returncode}) while this test was running" if t == running
                        else "apksim reported no end for this test: it started, and the run went on to other tests")
            else:
                head = (f"not run: the apksim process started for {len(unit)} tests of this class gave this one no result "
                        f"({why or f'exit {r.returncode}'})")
            out.append((t[0], t[1], "failed", head + ":\n" + text, sec))
    # A class-level failure beside results for every test (@AfterClass): an entry of its own, as one process reports it.
    for c, (s, st) in class_level.items():
        if c not in stood_in:
            out.append((c, "null", s, st, 0.0))
    # The process did not account for itself (it died, hung or failed at exit) and no test is there to put that on:
    # the run must still fail, as a process per test fails its test and one process gets a "(run)" entry.
    if why and not blamed:
        out.append(("(run)", f"incomplete (the group starting at {unit[0][0]}#{unit[0][1]})", "failed",
                    why + ":\n" + tail(r), 0.0))
    return out


CACHE_IN_IMAGE = "/opt/apksim/work"  # the Linux image's state folder: its cache goes with the container


def prepares(a):
    """Whether this run fills the APKs' caches ahead (apksim --prepare): tests in several processes at once, which on an
    empty cache would each translate the same classes on their first test's clock (docs/parallel.md "A machine's first
    run"). Not for a `--apksim "docker run ..."` with no folder mounted over the image's cache: what one container fills,
    the next does not have. That is said once, when there will be many."""
    if a.prepare == "off" or not (a.isolate and a.j > 1 or a.workers and a.workers > 1
                                  or a.shards > 1 and a.shard is None):
        return False
    run = container_run(LAUNCHER)
    if run is None or any(CACHE_IN_IMAGE in w and (":" in w or "=" in w) for w in LAUNCHER[run:]):
        return True
    if a.isolate and not PREPARE_SAID:
        PREPARE_SAID.append(True)
        print(f"every container starts with an empty class cache and translates the APKs' classes again: mount a folder "
              f"over it (-v apksim-cache:{CACHE_IN_IMAGE}/cache/classes), or run this script inside one container "
              "(docs/parallel.md)", file=sys.stderr)
    return False


PREPARE_SAID = []  # what prepares() said, once


def prepared(r):
    """Shows what a process started with --prepare did. False when that apksim is too old to know the option."""
    for said in re.findall(r"^\[apksim\] prepare: (.*)$", r.stderr, re.M):
        if said.startswith("stopped"):
            print(f"filling these APKs' caches {said}", file=sys.stderr)
        elif "filled already" not in said:
            print(f"first run of these APKs here: {said} before the tests (--prepare off leaves it to them)", file=sys.stderr)
    return not re.search(r"^unknown option --prepare", r.stderr, re.M)


def fill_failed(r):
    """Whether a listing that was to fill the caches too ([r]) is to be done again without that, as --prepare off does it:
    it ended before its result, or passed a --test-timeout that the wait for the fill (30 s at most, Prepare.await, and
    silent) may have used up. Filling only saves time, so it fails no run."""
    why = incomplete(r, parse(r.stdout))
    if not why or (r.timed_out or 0) > 60:  # (longer than any fill: the listing itself hangs)
        return False
    print(f"the process that listed the suite and filled these APKs' caches ended early ({why.splitlines()[0]}): listing the "
          "suite without filling them. Its last lines:", *r.stderr.splitlines()[-5:], sep="\n  ", file=sys.stderr)
    return True


def list_process(a, passthrough):
    """The listing process (apksim's result). In a run of many processes it fills the APKs' caches meanwhile, in the time
    the first of them take to boot: one JVM translating every class, rather than each of them the ones it loads."""
    if prepares(a):
        r = apksim(a.app, a.test, listing_args(a), passthrough + ["--prepare"])
        if prepared(r) and not fill_failed(r):
            return r
    return apksim(a.app, a.test, listing_args(a), passthrough)


def prepare(a, passthrough):
    """The same in a process of its own, for shards no listing comes before. (--workers lists in its first worker, which
    fills the caches as list_process's does: workers.Run.list_suite.)"""
    if prepares(a):
        prepared(apksim(a.app, a.test, [], passthrough + ["--prepare"]))


def count_or_auto(text):
    return text if text == "auto" else int(text)


def tests_machine(launcher):
    """The capacity.Machine that [launcher]'s processes run on: this one, or the container engine's (on a Mac, its VM).
    ValueError when the engine does not answer."""
    tool = next((i for i, w in enumerate(launcher) if os.path.basename(w) in CONTAINER_TOOLS), None)
    if tool is None:
        return capacity.machine()
    client = launcher[:next((i for i in range(tool, len(launcher)) if launcher[i] in ("run", "exec")), tool + 1)]
    m = capacity.engine_machine(client)
    if not m:
        raise ValueError(f"`{shlex.join(client)} info` does not say how large the machine is that the tests run on: give a "
                         "number instead of auto")
    return m


def default_jobs():
    """-j when nothing is said. (Not `auto`: that gives 2 on 4 cores where this gives 1, and where a container is held to 4
    of many cores 2 for 4, and neither was measured.)"""
    return max(1, min(4, (os.cpu_count() or 2) // 3))


def size_run(a, error):
    """-j, --shards, --workers and --prewarm as numbers: `auto` from the machine (capacity.py), saying what was chosen and why, and
    the budget of APKSIM_JOBS, which every process of this run then takes its slot from."""
    try:
        size_run_on(a, error, functools.lru_cache(None)(lambda: tests_machine(shlex.split(a.apksim or ""))))
    except ValueError as e:
        error(str(e))


def size_run_on(a, error, size):
    """size_run, where [size]() gives the Machine: called only when something is to be sized."""
    try:
        gate = capacity.shared_gate(ROOT, size=size)
        if gate:
            try:
                m = size() if a.isolate or a.workers or a.replay_worker else None
            except ValueError:
                m = None
            GATES[:] = [gate, capacity.pool_gate(gate, m)]
    except OSError as e:
        error(f"APKSIM_JOBS: {e}")
    a.auto = "auto" in (a.shards, a.workers) or a.isolate and a.j == "auto"  # (for what_bounded's advice)
    check_auto(a, error)
    for option, word in (("shards", "shard"), ("workers", "worker")):
        if getattr(a, option) == "auto":
            timed = affected.read_timings(a.timings)
            # (--workers with --shards N --shard I: this machine runs an Nth of the suite)
            n, why = capacity.shards(size(), sum(timed.values()) / max(1, a.shards if option == "workers" else 1) if timed else None)
            if gate and gate.slots < n:
                n, why = int(gate.slots), f"{why}, APKSIM_JOBS={gate.slots:g}"
            setattr(a, option, n)
            ahead = ""
            if option == "workers" and a.prewarm is None:  # (as many as workers, unless memory holds fewer)
                fit = capacity.ahead(size(), n)
                if fit is not None and fit < n:
                    a.prewarm, ahead = str(fit), f", at most {fit} booted ahead"
            print(f"{why}: {n} {word}{'s' if n > 1 else ''}{ahead}", file=sys.stderr)
    if a.j in (None, "auto") and not a.isolate:
        a.j = 1  # (not used)
    elif a.j is None and gate and os.environ["APKSIM_JOBS"] != "auto":
        a.j = int(gate.slots)
        print(f"APKSIM_JOBS={a.j}: {a.j} process{'es' if a.j > 1 else ''} at a time", file=sys.stderr)
    elif a.j is None:
        a.j = min(default_jobs(), int(gate.slots)) if gate else default_jobs()
    elif a.j == "auto":
        a.j, pool, why = capacity.jobs(size())
        if gate and gate.slots < a.j:
            a.j, pool, why = int(gate.slots), min(pool, 2 * int(gate.slots)), f"{why}, APKSIM_JOBS={gate.slots:g}"
        if a.prewarm is None:
            a.prewarm = str(pool)
        print(f"{why}: {a.j} process{'es' if a.j > 1 else ''} at a time"
              + (f", {a.prewarm} booted ahead" if a.prewarm.isdigit() else ""), file=sys.stderr)
    if a.prewarm is None:
        a.prewarm = "on"


KNOWN_SHARE = 0.8  # of the tests to run: with fewer known, remembered times plan nothing


def enough(known, tests):
    """Whether remembered times know enough of [tests] to plan them."""
    return sum(t in known for t in tests) >= max(1, KNOWN_SHARE * len(tests))


def recalled(a, tests, alone):
    """The times --workers plans [tests] by when no --timings were given: what earlier runs of this suite took, as --timings
    would have them, {(class, method): seconds}; or {}. [alone]: whether a test gets a process of its own.

    Not for --shards N --shard I: the machines of a CI matrix must all cut the suite alike, and each remembers times of its
    own, so tests would be lost. Nor do --shards and --isolate ask (docs/parallel.md "Remembered times" says why). Nor when
    the --timings given have no time in them: they pin the plan all the same."""
    if a.shards > 1 or a.timings or not REMEMBERED[0]:
        return {}
    known, out = REMEMBERED[0].read(), {}
    tests = [t for t in tests if t not in IGNORED]
    for t in tests:
        if t in known:  # (a figure of the other kind when there is none of this one: better than the median)
            of = known[t].get("alone" if alone(t) else "shared") or known[t].get("shared") or known[t]["alone"]
            out[t] = of[0] + (workers.ALONE_SECONDS if alone(t) else 0)
    if not enough(out, tests):
        return {}
    RECALLED[0] = True
    print("balanced by this suite's last times (--timings off: in the suite's order)", file=sys.stderr)
    return out


def remember(a, results):
    """Adds this run's test times to the suite's record: whether the same --workers run would now be planned by it. Those of
    tests that passed or were skipped: one that failed ended early, or waited out a timeout."""
    if a.coverage or a.record_deps or a.record:  # timing a probe or recording would change the next ordinary run
        return False
    if not REMEMBERED[0] or any(k == "log" for k, _ in a.e):  # (-e log true only lists)
        return False
    apart, ran = [re.compile(rx) for rx in a.isolate_classes], {}
    # A plain run's or a shard's process that ran one test (`-e class C#m`): its code was cold too.
    single = {t for turn in ACCOUNT.turns if len(turn.tests) == 1 for t in turn.tests} if not a.isolate and not a.workers else ()
    for c, m, status, _, seconds in results:
        t = (c, m)
        if status not in ("passed", "skipped") or seconds is None or not c or m in (None, "null"):
            continue
        alone = t in RETRIED or (t not in GROUPED if a.isolate else bool(a.workers) and any(rx.search(c) for rx in apart))
        if alone:  # (its time in the report is its process's)
            if t not in PHASES:
                continue
            seconds = PHASES[t][1]
        cells = [(cell, n) for cell, n in CPU.get(t, ()) if cell[0] is not None and t not in RETRIED]  # (all its attempts')
        peaks = [cell[1] for cell, _ in cells if alone and cell[1] is not None]
        ran[t] = ("alone" if alone or t in single else "shared",
                  [seconds, sum(cell[0] / n for cell, n in cells) if cells else None, max(peaks, default=None)])
    return bool(ran) and REMEMBERED[0].add(ran) and a.shards == 1 and not a.timings \
        and enough(REMEMBERED[0].read(), {r[:2] for r in results} - IGNORED)


def start_pool(a, passthrough):
    """--isolate's pool of pre-warmed processes (--prewarm on), or None."""
    # Twice -j: a pool of -j often had its next process still booting when a short test ended (docs/test-pool.md).
    size = 2 * a.j if a.prewarm == "on" else 0 if a.prewarm == "off" else int(a.prewarm)
    if not a.isolate or size < 1:
        return None
    return Pool(size, (a.app, a.test, isolated_args(a), passthrough))


def what_bounded(a, timings, kept=False):
    """Prints the block that says what bounded the run (accounting.py) on stderr: its figures as (name, value)
    pairs, for the XML, or None when no test ran. [kept]: the same run again is planned by this one's times. It only observes: an
    error in it is reported, and the run's result stands."""
    if a.isolate:
        slots, flag = a.j, "-j"
    elif a.workers:
        slots, flag = a.workers, "--replay-worker" if a.replay_worker else "--workers"
    else:
        slots = a.shards if a.shard is None else 1
        flag = "--shard" if a.shard is not None else "--shards" if a.shards > 1 else None
    if ACCOUNT.error:
        warn(f"instrument.py: could not say what bounded the run ({ACCOUNT.error})")
        return None
    try:
        account = ACCOUNT.report(slots, flag, timings, units=workers.HANDED[0] if a.workers else None, auto=a.auto, kept=kept,
                                 budget=(GATES[0].slots, os.environ["APKSIM_JOBS"] == "auto") if GATES else None)
        if account:
            figures = list(accounting.properties(account))  # (here, so that an error in it cannot cut the XML short)
            if not a.suite_report:  # (--suites says it once, of all its suites)
                print("\n".join(accounting.lines(account)), file=sys.stderr)
            return figures
        return None
    except Exception as e:
        warn(f"instrument.py: could not say what bounded the run ({type(e).__name__}: {e})")
        return None


def options(**more):
    """The parser of one run's arguments, those before `--`."""
    p = argparse.ArgumentParser(usage=__doc__, **more)
    p.add_argument("app")
    p.add_argument("test")
    p.add_argument("--isolate", action="store_true")
    p.add_argument("--run-ignored", action="store_true",
                   help="--isolate: give @Ignore'd tests a process each, as the Orchestrator does (by default they "
                   "are reported ignored without one)")
    p.add_argument("--keep-class-errors", action="store_true",
                   help="keep listed initializationError entries in --isolate's and --shards' suites (the orchestrator drops "
                   "them; --workers always keeps them)")
    p.add_argument("-j", type=count_or_auto, metavar="N|auto")  # (the default: size_run)
    p.add_argument("--shards", type=count_or_auto, default=1, metavar="N|auto")
    p.add_argument("--xml")
    p.add_argument("--apksim")
    p.add_argument("--engine", choices=("apksim", "art"), default="apksim",
                   help="ART runs guest JUnit tests without the JVM class cache")
    p.add_argument("-e", nargs=2, action="append", default=[], metavar=("KEY", "VALUE"))
    p.add_argument("--bundles")
    p.add_argument("--bundles-local")
    p.add_argument("--shard-label", help="the name --bundles' index.json gives this machine's tests (default: shard-I with "
                                         "--shard I, else all); scripts/bundle-index.py merges the shards' indexes")
    p.add_argument("--record", choices=["failed", "all"])
    p.add_argument("--record-dir", metavar="DIR")
    p.add_argument("--record-local", metavar="PATH")
    p.add_argument("--record-size", metavar="WxH")
    p.add_argument("--record-fps", type=int, metavar="N")
    p.add_argument("--record-format", choices=["avi", "mp4"])
    p.add_argument("--record-deps", metavar="FILE")
    p.add_argument("--coverage", metavar="DIR", help="hit counts per method and line (docs/coverage.md): DIR gets one file "
                   "per process and, after the run, jacoco.xml, lcov.info and index.html")
    p.add_argument("--coverage-local", metavar="PATH", help="with --apksim: DIR as seen here")
    p.add_argument("--mapping", metavar="FILE", help="--coverage: an R8 mapping.txt, to report original names")
    p.add_argument("--source-prefix", default="", help="--coverage: put before the paths in lcov.info")
    p.add_argument("--affected-by", metavar="FILE")
    p.add_argument("--changed", nargs="+", action="extend", default=[], metavar="PATH")
    p.add_argument("--diff", metavar="REV")
    p.add_argument("--repo", default=".")
    p.add_argument("--ignore", action="append", default=[], metavar="GLOB")
    p.add_argument("--timings", action="append", default=[], metavar="XML|off",
                   help="an earlier run's --xml, whose times plan this run; off: neither use nor keep this suite's remembered times")
    p.add_argument("--shard", type=int, metavar="I")
    p.add_argument("--grant-permissions", action="store_true",
                   help="start every test with the app's runtime permissions granted, as adb install -g (apksim's "
                        "--permissions grant)")
    p.add_argument("--exit-marks", action="store_true",
                   help="--isolate: show, per test, where its process's exit time went (apksim's profile, class cache, "
                        "scratch removal, cache sweep, and the threads still alive)")
    p.add_argument("--reap-early", type=float, default=0, metavar="SEC",
                   help="--isolate: a process counts as done, and its slot free, once it has printed its result and "
                        "exit status; its teardown goes on in the background for SEC s at most, then it is killed (0: off)")
    p.add_argument("--order", choices=("interleave", "longest-first", "suite"), default="interleave",
                   help="--isolate --timings: the order tests start in (default interleave: alternately the longest and shortest)")
    p.add_argument("--test-timeout", type=float, default=TEST_TIMEOUT, metavar="SEC")
    p.add_argument("--prewarm", metavar="on|off|N",
                   help="--isolate: keep test processes booted ahead (2 x -j of them with on, the default, else N), each "
                        "booting what no test decides and then taking one test (docs/test-pool.md). --workers: processes booted "
                        "ahead for recycling and --isolate-classes (on: as many as workers)")
    p.add_argument("--prepare", choices=("on", "off"), default="on",
                   help="fill the APKs' caches once before several processes run tests (on, the default: the first run of an "
                        "APK on a machine pays for it, the next ones a fraction of a second; off: each process fills what it uses)")
    p.add_argument("--group-size", type=int, metavar="N",  # (None becomes 1 in workers.check)
                   help="--isolate: a process runs up to N tests of one class, then exits (default 1: a process per test); "
                        "--workers: a unit's largest size")
    p.add_argument("--group-seconds", type=float, default=0, metavar="T",
                   help="--group-size with --timings: a group also ends before its tests' measured times pass T s")
    p.add_argument("--isolate-classes", action="append", default=[], metavar="REGEX",
                   help="--group-size: classes (re.search on the name) that keep a process per test; repeatable")
    p.add_argument("--retry-isolated", type=int, default=0, metavar="N",
                   help="--group-size: a test that failed in a shared process runs again in one of its own, up to N "
                        "times; the last attempt wins and the JUnit XML marks it")
    p.add_argument("--workers", type=count_or_auto, metavar="N|auto",
                   help="N processes that stay up and take the next class, or slice of one, when they finish one")
    p.add_argument("--recycle-tests", type=int, default=0, metavar="N", help="--workers: a process ends after N tests")
    p.add_argument("--recycle-seconds", type=float, default=0, metavar="T", help="--workers: a process ends after T s")
    p.add_argument("--replay-worker", nargs=2, metavar=("XML", "CLASS#METHOD"),
                   help="run a test of an earlier --workers run (its --xml) after the tests its worker ran before it")
    # How --suites runs this one (suites.py): where to leave the run's figures, for the one summary of them all.
    p.add_argument("--suite-report", help=argparse.SUPPRESS)
    return p


def check_auto(a, error):
    """The options that `auto` is not for, before anything is sized."""
    if a.shards == "auto" and (a.isolate or a.workers or a.shard is not None):
        error("--shards auto is for shards on this machine: with --isolate use -j auto, with --workers use --workers auto, and "
              "with --shard I give the number of machines")
    if a.isolate and a.workers == "auto":  # (as workers.check says it)
        error("--workers auto and --isolate: give one of them")


def check_options(p, a, argv, passthrough):
    """Everything that can be said against a run's options ([a], parsed from [argv], with numbers for `auto`) before it does
    anything: a usage error (p.error). Also what --suites checks each of its suites with."""
    workers.check(p, a, argv)
    if a.grant_permissions and "--permissions" in passthrough:
        p.error("--grant-permissions is --permissions grant: give one of them")
    if a.group_size < 1:
        p.error("--group-size N: at least 1 (a process per test)")
    if not a.isolate and not a.workers and (a.group_size > 1 or a.group_seconds or a.isolate_classes or a.retry_isolated):
        p.error("--group-size, --group-seconds, --isolate-classes and --retry-isolated need --isolate or --workers")
    if a.group_size < 2 and not a.workers and (a.group_seconds or a.isolate_classes or a.retry_isolated):
        p.error("--group-seconds, --isolate-classes and --retry-isolated need --group-size N, N > 1")
    if a.group_seconds < 0 or a.retry_isolated < 0:
        p.error("--group-seconds T and --retry-isolated N: not negative")
    if a.group_seconds and not a.timings:
        p.error("--group-seconds T needs --timings XML (an earlier run's --xml): it adds up measured times")
    try:
        for rx in a.isolate_classes:
            re.compile(rx)
    except re.error as e:
        p.error(f"--isolate-classes: {e}")
    if a.prewarm not in ("on", "off") and not (a.prewarm.isdigit() and int(a.prewarm) >= 0):
        p.error("--prewarm on|off|N: N processes kept booted ahead (on: twice -j)")
    if a.test_timeout < 0:
        p.error("--test-timeout SEC: 0 for no limit, else the seconds a process may go without a test starting or ending")
    if a.bundles_local and not a.bundles:
        p.error("--bundles-local needs --bundles DIR")
    if a.bundles:
        try:
            redactions(passthrough)
        except ValueError as e:
            p.error(str(e))
    if a.coverage and a.record_deps:
        p.error("--coverage and --record-deps both put probes in the classes: run them one at a time")
    if a.record:
        if not a.record_dir:
            p.error("--record needs --record-dir DIR")
        if a.record_size and not re.fullmatch(r"\d+x\d+", a.record_size):
            p.error("--record-size WxH, e.g. 1280x720")
        if a.record_fps is not None and not 1 <= a.record_fps <= 30:
            p.error("--record-fps N: 1 to 30")
    elif a.record_dir or a.record_local or a.record_size or a.record_fps or a.record_format:
        p.error("--record-dir, --record-local, --record-size, --record-fps and --record-format need --record failed|all")
    if a.shards > 1 and a.isolate and a.shard is None:
        p.error("--shards with --isolate splits the tests over machines, and each runs its own: give --shard I")
    if a.shard is not None and not 0 <= a.shard < a.shards:
        p.error("--shard I runs shard I of --shards N: 0 <= I < N")
    if a.shards > 1 and any(k in ("numShards", "shardIndex") for k, _ in a.e):
        p.error("--shards sets which tests each shard runs itself (-e numShards and shardIndex)")
    if a.record_deps and a.affected_by:
        p.error("--record-deps records the whole suite; run it without --affected-by")
    if (a.changed or a.diff) and not a.affected_by:
        p.error("--changed and --diff need --affected-by DEPS (a file --record-deps wrote)")
    if a.affected_by and not (a.changed or a.diff):
        p.error("--affected-by needs --changed PATH... or --diff REV")


def split_arguments(argv):
    """(instrument.py's own arguments, the ones after `--`, for apksim)."""
    at = argv.index("--") if "--" in argv else len(argv)
    return argv[:at], argv[at + 1:]


def timings_given(a, error):
    """--timings off taken out of a.timings: whether this suite's remembered times are used and kept."""
    remembers = a.timings != ["off"]
    if not remembers:
        a.timings = []
    elif "off" in a.timings:
        error("--timings off does not go with --timings XML")
    return remembers


def main():
    with contextlib.ExitStack() as stack:
        run(stack)


def run(stack):
    global TEST_TIMEOUT, REAP_EARLY, EXIT_MARKS, ENGINE
    argv, passthrough = split_arguments(sys.argv[1:])
    if any(x.split("=")[0] == "--suites" for x in argv):
        if os.name == "nt":
            sys.exit("--suites needs Unix file locks and signals. Run one suite at a time on Windows.")
        sys.exit(suites.main(sys.modules[__name__], argv, passthrough, stack))
    p = options()
    a = p.parse_args(argv)
    if os.name == "nt":
        if a.engine != "art" or a.apksim:
            p.error("on Windows use --engine art without --apksim to run the local interpreter")
        if any(not k.strip() for k, v in a.e):
            p.error("expected -e KEY VALUE")
        if a.suite_report:
            p.error("--suite-report needs --suites, which is unavailable on Windows")
        if a.bundles_local or a.record_local or a.coverage_local:
            p.error("on Windows give local directories directly with --bundles, --record-dir and --coverage")
        import art_jdk
        LAUNCHER[:] = art_jdk.windows_launcher(art_jdk.native_heap(a.app, passthrough), a.app)
    remembers = timings_given(a, p.error)
    size_run(a, p.error)  # (first: workers.check and prepares(a) read the numbers)
    check_options(p, a, argv, passthrough)
    ENGINE = a.engine
    if ENGINE == "art":
        if a.record_format == "mp4":
            print("[apksim] ART has no H.264 encoder, recording AVI instead", file=sys.stderr)
            a.record_format = "avi"
        if "--engine" in passthrough:
            p.error("choose --engine once, before --")
        a.prepare = "off"
    if a.grant_permissions:
        passthrough = ["--permissions", "grant"] + passthrough
    alone = [re.compile(rx) for rx in a.isolate_classes]
    TEST_TIMEOUT = a.test_timeout
    REAP_EARLY, EXIT_MARKS = (a.reap_early if a.isolate else 0), a.exit_marks
    signal.signal(signal.SIGINT, interrupted)
    signal.signal(signal.SIGTERM, interrupted)
    if os.name != "nt":
        signal.signal(signal.SIGHUP, interrupted)
        repeat_signals()
    outputs = prepare_outputs(a, stack, p.error)
    redact = []
    if a.bundles:
        redact = redactions(passthrough)
        passthrough = passthrough + ["--bundles", a.bundles]
    if a.coverage:
        cov_dir = a.coverage_local or a.coverage
        passthrough = passthrough + ["--coverage", a.coverage]
    if a.record:
        passthrough = passthrough + ["--record", a.record, "--record-dir", a.record_dir]
        if a.record_size:
            passthrough += ["--record-size", a.record_size]
        if a.record_fps:
            passthrough += ["--record-fps", str(a.record_fps)]
        if a.record_format:
            passthrough += ["--record-format", a.record_format]
    if a.apksim:
        LAUNCHER[:] = shlex.split(a.apksim)

    t0 = time.time()
    # (Any docker command is a client, `docker exec` too, whose CPU and memory are not the tests'.)
    ACCOUNT.begin(t0, any(os.path.basename(w) in CONTAINER_TOOLS for w in LAUNCHER))
    results = []  # (class, method, status, stack, seconds)
    if a.record_deps:
        passthrough = ["--jvm", "-Dapksim.deps=true"] + passthrough

    listing, selected, pool = None, None, None  # selected: the tests to run, when not every test a.e names
    if a.affected_by:
        doc = affected.read_deps(a.affected_by)
        changed = affected.changed_files(a.changed, a.diff, a.repo)
        try:  # classes the recorded build did not have (new files): from the APKs as they are now
            now = affected.source_map([a.app, a.test], doc["packages"])
        except OSError as e:  # (with --apksim the APKs may be named for another file system)
            print(f"could not read the APKs' classes here ({e}): only the recorded build's are known", file=sys.stderr)
            now = {}
        classes, notes = affected.affected_classes(doc, changed, now, a.ignore)
        if classes is None:
            print(f"running every test: {notes}", file=sys.stderr)
        else:
            for n in notes:
                print("  " + n, file=sys.stderr)
            listing = list_suite(a, passthrough)
            selected, unknown = affected.select(doc, listing, classes)
            print(f"{len(selected)} of {len(listing)} tests affected by {len(changed)} changed files"
                  + (f" ({unknown} of them new or not recorded)" if unknown else ""), file=sys.stderr)
    timings = affected.read_timings(a.timings)
    if remembers:
        REMEMBERED[0] = suitetimes.suite(suitetimes.folder(capacity.state_folder(ROOT)), a.app, a.test)
    if a.workers:
        results = workers.run(sys.modules[__name__], p, a, passthrough, selected, timings)
    elif a.shards > 1 and not a.isolate and (timings or selected is not None):
        # Shards by measured time (or, without timings, by count), each named with -e class.
        if listing is None:
            listing = list_suite(a, passthrough)
        lists, totals = affected.balance(selected if selected is not None else listing, timings, a.shards)
        which = range(a.shards) if a.shard is None else [a.shard]
        print(f"{a.shards} shards by " + ("measured time" if timings else "count") + ", predicted "
              + ", ".join(f"{totals[i]:.0f} s" for i in range(a.shards))
              + ("" if a.shard is None else f"; running shard {a.shard}"), file=sys.stderr)

        def balanced(i):
            start = time.time()
            got = run_tests(a, passthrough, listing, lists[i], f" (shard {i + 1} of {a.shards})") if lists[i] else []
            print(f"  shard {i + 1} of {a.shards}: {len(got)} tests in {time.time() - start:.1f} s", file=sys.stderr)
            return got

        with concurrent.futures.ThreadPoolExecutor(len(which)) as pool:
            for got in pool.map(balanced, which):
                results += got
    elif a.shards > 1 and not a.isolate:
        which = range(a.shards) if a.shard is None else [a.shard]
        print(f"{a.shards} shards, one process each, " + ("all at once" if a.shard is None else f"running shard {a.shard}"),
              file=sys.stderr)

        prepare(a, passthrough)

        def shard(i):
            sa = argparse.Namespace(**vars(a))
            sa.e = a.e + [("numShards", str(a.shards)), ("shardIndex", str(i))]
            start = time.time()
            got = one_process(sa, passthrough, f" (shard {i + 1} of {a.shards})")
            print(f"  shard {i + 1} of {a.shards}: {len(got)} tests in {time.time() - start:.1f} s", file=sys.stderr)
            return got

        with concurrent.futures.ThreadPoolExecutor(len(which)) as pool:
            for got in pool.map(shard, which):
                results += got
    elif not a.isolate:
        results = run_tests(a, passthrough, listing, selected) if selected is not None else one_process(a, passthrough)
    elif selected is not None:
        tests = selected
        print(f"{len(tests)} tests, {a.j} at a time, each in its own process", file=sys.stderr)
    else:
        pool = start_pool(a, passthrough)  # (its processes boot while the suite is listed)
        listed = list_process(a, passthrough)
        note_ignored(a, parse(listed.stdout))
        tests = drop_class_errors(a, [(c, m) for c, m, _, _ in listed_tests(parse(listed.stdout))])
        why = incomplete(listed, parse(listed.stdout))
        if why:
            sys.stderr.write(listed.stderr[-4000:])
            results.append(("(listing)", "incomplete", "failed", why + ":\n" + listed.stderr[-4000:], None))
        print(f"{len(tests)} tests, {a.j} at a time, each in its own process", file=sys.stderr)

    if a.isolate:
        planned = None  # the groups, cut before the shards when --group-size is on
        if a.shards > 1:  # this machine's share: balanced by measured time (by count without timings)
            if a.group_size > 1:
                # Groups first, then whole groups to machines: splitting the tests first leaves a class's tests on
                # different machines, most groups with one test (issue 358). @Ignore'd tests need no process.
                alone = [re.compile(rx) for rx in a.isolate_classes]
                suite_pos = {t: i for i, t in enumerate(tests)}
                runnable = [t for t in tests if t not in IGNORED]
                all_units = plan_units(runnable, timings, a.group_size, a.group_seconds, alone)
                ulists, totals = balance_units(all_units, timings, a.shards)
                planned = ulists[a.shard]
                # each @Ignore'd test is reported by one shard only: round-robin in suite order
                mine = [t for i, t in enumerate(t for t in tests if t in IGNORED) if i % a.shards == a.shard]
                tests = [t for u in planned for t in u] + mine
                tests.sort(key=lambda t: suite_pos[t])
                print(f"{a.shards} shards of whole groups by " + ("measured time" if timings else "count")
                      + ", predicted " + ", ".join(f"{t:.0f} s" for t in totals) + f"; running shard {a.shard}",
                      file=sys.stderr)
            else:
                lists, totals = affected.balance(tests, timings, a.shards)
                print(f"{a.shards} shards by " + ("measured time" if timings else "count") + ", predicted "
                      + ", ".join(f"{t:.0f} s" for t in totals) + f"; running shard {a.shard}", file=sys.stderr)
                tests = lists[a.shard]
        suite_order = {t: i for i, t in enumerate(tests)}
        # @Ignore'd tests (as the listing reported them) are reported ignored without a process: one would only start
        # up, report the test ignored and exit. (Its runner listeners would not hear of it either: apksim sets none up
        # in a process whose every test is ignored.)
        skipped = [t for t in tests if t in IGNORED]
        if skipped:
            tests = [t for t in tests if t not in IGNORED]
            print(f"{len(skipped)} @Ignore'd tests reported ignored without a process", file=sys.stderr)
            for t in skipped:
                results.append((t[0], t[1], "ignored", "", 0.0))
        order = a.order if timings else "suite"
        if planned is None:  # (with shards, the groups were planned above, without the @Ignore'd tests)
            planned = plan_units(tests, timings, a.group_size, a.group_seconds, alone)
        units = order_units(planned, timings, order)
        shared = sum(1 for u in units if len(u) > 1)
        print(f"{len(tests)} tests to run" + ("" if order == "suite" else f", {order.replace('-', ' ')}")
              + (f", in {len(units)} processes ({shared} of them groups of up to {a.group_size} tests of a class"
                 + (f" or {a.group_seconds:g} s" if a.group_seconds else "") + ")" if a.group_size > 1 else ""),
              file=sys.stderr)

        if pool is None:
            pool = start_pool(a, passthrough)
        if pool:
            pool.set_total(len(units))

        def one(unit):
            start = time.time()
            r = apksim(a.app, a.test, isolated_args(a), passthrough, pool,
                       [("class", ",".join(f"{escape_selector(c)}#{escape_selector(m)}" for c, m in unit))])
            got = unit_results(unit, r, time.time() - start - r.waited)
            # A group's start-up and exit are its process's: shown with the tests that began and ended it.
            keys = sorted((t for t in unit if t in r.phases), key=lambda t: r.phases[t][0]) if len(unit) > 1 else []
            if r.exit_marks:
                MARKS[unit[-1]] = r.exit_marks
            for t in unit:
                CPU.setdefault(t, []).append((r.cpu, len(unit)))  # (a retry's process adds to the first attempt's share)
                if len(unit) > 1:
                    GROUPED[t] = len(unit)
                if r.pooled:
                    POOLED.add(t)
            if len(unit) == 1:
                if unit[0] in r.phases:  # (kept even when the process then died or hung at exit)
                    PHASES[unit[0]] = r.phases[unit[0]]
            elif keys:  # a group: the first test's start-up, the last one's exit, each test's own time
                for t in keys:
                    PHASES[t] = (r.phases[keys[0]][0] if t == keys[0] else 0.0, r.phases[t][1],
                                 r.phases[keys[-1]][2] if t == keys[-1] else 0.0)
            return got

        def report(res):
            ph = PHASES.get((res[0], res[1]))
            print(f"  {res[2]:8} {res[0]}#{res[1]}  {res[4]:.1f} s"
                  + (f" (start-up {ph[0]:.1f} s, test {ph[1]:.1f} s, exit {ph[2]:.1f} s)" if ph else ""),
                  file=sys.stderr)
            if EXIT_MARKS and MARKS.get((res[0], res[1])):
                print(f"      exit: {MARKS[(res[0], res[1])]}", file=sys.stderr)

        with concurrent.futures.ThreadPoolExecutor(a.j) as threads:
            for got in threads.map(one, units):
                for res in got:
                    results.append(res)
                    report(res)
        if pool:
            pool.close()
            pool = None
        # A group's tests that never started because its process died have no result of their own: each gets a process
        # (as one process's tests left without a result do), whatever --retry-isolated says. It is their first attempt.
        unrun = [i for i, res in enumerate(results) if res[2] == "failed" and GROUPED.get((res[0], res[1]), 1) > 1
                 and (res[3] or "").startswith("not run:")]
        if unrun:
            print(f"{len(unrun)} tests of groups whose process ended early never started: each runs in a process of its own",
                  file=sys.stderr)

            def first_run(i):
                t = (results[i][0], results[i][1])
                PHASES.pop(t, None)
                GROUPED.pop(t, None)
                res = one([t])[0]
                return i, (t[0], t[1]) + tuple(res[2:])

            with concurrent.futures.ThreadPoolExecutor(a.j) as threads:
                for i, res in threads.map(first_run, unrun):
                    results[i] = res
                    report(res)
        if a.retry_isolated:
            # A test that failed beside others (or whose shared process died) gets a process of its own: a neighbour's
            # state does not fail the run, and a real failure fails again in a clean process. The last attempt wins.
            again = [i for i, res in enumerate(results) if res[2] == "failed" and GROUPED.get((res[0], res[1]), 1) > 1]
            if again:
                print(f"{len(again)} tests failed in a shared process: each runs again in a process of its own"
                      + (f", up to {a.retry_isolated} times" if a.retry_isolated > 1 else ""), file=sys.stderr)

            def retry(i):
                t = (results[i][0], results[i][1])
                first = (results[i][3] or "").strip().splitlines()
                res, attempts = results[i], 0
                while res[2] == "failed" and attempts < a.retry_isolated:
                    attempts += 1
                    PHASES.pop(t, None)
                    if ENGINE == "art":
                        prepare_art_retry(a, *t)
                    res = one([t])[0]
                    res = (t[0], t[1]) + tuple(res[2:])
                if res[2] != "failed" and ENGINE != "art":
                    workers.forget_failure(sys.modules[__name__], a, t)
                RETRIED[t] = (attempts, first[0] if first else "")
                GROUPED.pop(t, None)
                return i, res

            if again:
                with concurrent.futures.ThreadPoolExecutor(a.j) as threads:
                    for i, res in threads.map(retry, again):
                        results[i] = res
                        report(res)
                still = sum(1 for i in again if results[i][2] == "failed")
                print(f"  of those {len(again)}, {len(again) - still} passed alone and {still} failed again", file=sys.stderr)
        results.sort(key=lambda r: suite_order.get((r[0], r[1]), len(suite_order)))  # (reported in the suite's order)
        if pool:
            pool.close()
        for t in list(REAPERS):  # (--reap-early: their processes' CPU times are known once they have ended)
            t.join()

    results = unmatched_once(results)
    if a.suite_report:
        results, unmatched = left_to_suites(a.e, results)
    failed = [r for r in results if r[2] == "failed"]
    for c, m, s, st, _ in failed:
        print(f"\nFAILED {c}#{m}\n{st}", file=sys.stderr)
    counts = {s: sum(1 for r in results if r[2] == s) for s in sorted({r[2] for r in results})}
    print(f"{len(results)} tests in {time.time() - t0:.1f} s: " + ", ".join(f"{n} {s}" for s, n in counts.items()))
    if GATES and not a.suite_report:
        print(f"APKSIM_JOBS={GATES[0].slots:g}: {len(WAITED)} waits for a slot, {sum(WAITED):.1f} s in all",
              file=sys.stderr)
    try:
        kept = remember(a, results)
    except Exception:  # an optional timing record must never cost the run its report
        kept = False
    account = what_bounded(a, bool(timings) or RECALLED[0], kept)
    if account and RECALLED[0]:
        account.append(("apksim.run.timings", "remembered"))
    bundles = collect_bundles(a.bundles_local or a.bundles, results, redact) if a.bundles else {}
    if a.bundles:
        write_index(a.bundles_local or a.bundles, results, bundles, redact)
        print(f"{len(bundles)} failure bundles: {os.path.join(a.bundles_local or a.bundles, 'index.html')}", file=sys.stderr)
    if a.workers:
        workers.notes(results, bundles, a.xml)
    recordings = collect_recordings(a.record_local or a.record_dir, results) if a.record else {}
    if a.record:
        print(f"{len(recordings)} recordings in {a.record_local or a.record_dir}", file=sys.stderr)
    if a.bundles:
        write_index_json(a.bundles_local or a.bundles, results, bundles, recordings,
                         a.shard_label or (f"shard-{a.shard}" if a.shard is not None else "all"), redact)
    if a.xml:
        xml_dir = os.path.dirname(os.path.abspath(a.xml))
        with open(a.xml, "w", encoding="utf-8") as f:
            f.write('<?xml version="1.0" encoding="UTF-8"?>\n')
            f.write(f'<testsuite name="apksim" tests="{len(results)}" failures="{len(failed)}" '
                    f'skipped="{sum(1 for r in results if r[2] in ("ignored", "skipped"))}">\n')
            if account:
                f.write("  <properties>" + "".join(f"<property name={quoteattr(k)} value={quoteattr(v)}/>"
                                                   for k, v in account) + "</properties>\n")
            for c, m, s, st, sec in results:
                f.write(f'  <testcase classname={quoteattr(c or "")} name={quoteattr(m or "")}'
                        + (f' time="{sec:.3f}"' if sec is not None else "") + ">")
                bundle = bundles.get((c, m))
                rel = os.path.relpath(bundle, xml_dir) if bundle else None
                movie = recordings.get((c, m))
                mrel = os.path.relpath(movie, xml_dir) if movie else None
                mstart = recording_start(movie) if movie else None
                ph = PHASES.get((c, m))
                pooled = (c, m) in POOLED
                shares = [cell[0] / n for cell, n in CPU.get((c, m), ()) if cell[0] is not None]
                peaks = [cell[1] for cell, _ in CPU.get((c, m), ()) if cell[1] is not None]
                group = GROUPED.get((c, m))
                tried = RETRIED.get((c, m))
                placed = workers.properties((c, m))
                if placed or rel or mrel or ph or pooled or shares or group or tried:
                    f.write("<properties>"
                            + ('<property name="apksim.pooled" value="true"/>' if pooled else "")
                            + (f'<property name="apksim.cpu_seconds" value="{sum(shares):.3f}"/>' if shares else "")
                            + (f'<property name="apksim.peak_rss_mb" value="{max(peaks):.0f}"/>' if peaks else "")
                            + (f'<property name="apksim.group_tests" value="{group}"/>' if group else "")
                            + (f'<property name="apksim.retried" value="{tried[0]}"/>'
                               f'<property name="apksim.shared_failure" value={quoteattr(tried[1])}/>' if tried else "")
                            + placed
                            + (f'<property name="apksim.startup_seconds" value="{ph[0]:.3f}"/>'
                               f'<property name="apksim.exit_seconds" value="{ph[2]:.3f}"/>' if ph else "")
                            + (f'<property name="apksim.bundle" value={quoteattr(rel)}/>' if rel else "")
                            + (f'<property name="apksim.recording" value={quoteattr(mrel)}/>' if mrel else "")
                            + (f'<property name="apksim.recording.startEpochMs" value="{mstart}"/>' if mstart else "")
                            + "</properties>")
                if s == "failed":
                    f.write(f"<failure message={quoteattr(st.splitlines()[0] if st else '')}>{escape(st)}</failure>")
                elif s in ("ignored", "skipped"):
                    f.write("<skipped/>")
                if rel or mrel:
                    # GitLab's and Jenkins' JUnit attachments: a screenshot, and the movie, shown with the test.
                    att = []
                    if rel:
                        shot = "screen.png" if os.path.exists(os.path.join(bundle, "screen.png")) else "failure.txt"
                        att.append(f"[[ATTACHMENT|{os.path.join(rel, shot)}]]")
                    if mrel:
                        att.append(f"[[ATTACHMENT|{mrel}]]")
                    f.write(f"<system-out>{escape(chr(10).join(att))}</system-out>")
                f.write("</testcase>\n")
            f.write("</testsuite>\n")
    if a.suite_report:
        suites.write_report(a.suite_report, results, time.time() - t0, ACCOUNT, workers.HANDED[0] if a.workers else None, unmatched)
    if a.record_deps:
        affected.write_deps(a.record_deps, RECORDED, [a.app, a.test])
    if a.coverage:
        try:
            coverage.write_reports(glob.escape(cov_dir), out=cov_dir, mapping=a.mapping, source_prefix=a.source_prefix)
        except SystemExit as e:  # no process wrote a file (nothing ran): the run's own result decides the exit
            print(e, file=sys.stderr)
    finish_outputs(outputs, results)
    if selected is not None and not selected and not failed:
        print("no test is affected by the change", file=sys.stderr)
        sys.exit(0)
    # No results at all fails a run (no tests found), except for a shard, which can be empty by design (more shards
    # than tests, a selection smaller than the CI matrix): a process that did not finish has a "(run)" entry anyway.
    # A suite that listed and held nothing but left-out initializationError entries is a run of no tests, as the
    # orchestrator's is.
    if not results and DROPPED_CLASS_ERRORS:
        print("no tests left to run after leaving out initializationError entries", file=sys.stderr)
        sys.exit(0)
    if not results and a.shards == 1 and (a.isolate or a.workers):  # (not every empty listing has JUnit's error)
        say_no_match(a)
    sys.exit(1 if failed or (not results and a.shards == 1) else 0)


if __name__ == "__main__":
    main()
