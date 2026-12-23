# Test workers

`instrument.py --workers N` runs a suite in N processes that stay up and take their work from one queue: each is handed
the next unit, a class or a slice of one, when it has finished the last, until none is left. `--shards N` fixes each
process's tests before the run, so the run ends when the unluckiest shard does, and a shard balanced by an earlier run's
times still depends on them being right. With workers nobody waits long for anybody: a process that gets short tests
takes more of them.

```bash
scripts/instrument.py app.apk app-androidTest.apk --workers 4 --xml junit.xml
scripts/instrument.py app.apk app-androidTest.apk --workers auto --xml junit.xml                   # as many as suit the machine
scripts/instrument.py app.apk app-androidTest.apk --workers 4 --timings last.xml --xml junit.xml   # longest units first
scripts/instrument.py app.apk app-androidTest.apk --workers 4 --recycle-tests 200 --retry-isolated 1
```

What a worker shares is what a shard shares: Robolectric resets the framework and the app's data between tests, the
app's statics carry over. A class that cannot run at all (`initializationError`: a `@BeforeClass` that is not static, say) fails
the run as it does in one process and with `--shards N`; `--isolate` and `--shards N --timings` leave such a class out, with a warning,
unless given `--keep-class-errors`. So a suite that passes with `--shards` passes with workers, unless a test depends on which
tests ran before it; with workers that order is not the same from run to run (see "Which worker ran a test").

## Options

- **`--workers N`**: how many processes run at once. It replaces `--shards N` on one machine, `--isolate` and `-j`.
  `auto` takes the number from the machine's cores and free memory, as `--shards auto` does, and prints it ([parallel.md](parallel.md#sized-to-the-machine)).
- **`APKSIM_JOBS`** in the environment: the workers of every run that has it share that many slots, each keeping its own while there is work
  for it ([parallel.md](parallel.md#one-budget-for-several-runs)).
- **Units.** A class's tests in the suite's order, cut every 10 tests, so a class of hundreds does not hold the end of
  the run. With `--timings XML` (an earlier run's `--xml`) the cut is by time instead: a unit is at most a twelfth of a
  worker's share of the run (at least 1 s), and the longest units start first. Without `--timings` the times of this machine's
  earlier runs of the suite do the same, if there are any ([parallel.md](parallel.md#remembered-times); `--timings off`: not). `--group-size N` and `--group-seconds T`
  set the cut themselves (`--group-size 1`: a unit a test). A class's `@BeforeClass` and `@AfterClass` run once per unit of it, as they run in every shard that
  has some of its tests; `--group-size` larger than the class keeps it whole.
- **`--recycle-tests N`, `--recycle-seconds T`**: a process ends before it would pass N tests, or at the first unit's end after
  T s, and a fresh one takes over: for a suite whose statics, threads or memory pile up. The next process boots ahead, once
  a worker is past half of its N or T (`--prewarm N`: at most N waiting, by default as many as workers, with `--workers auto` no more than memory holds; `off`: none).
- **`--isolate-classes REGEX`** (repeatable): those classes get a process per test, in the same queue. Each is a worker's
  process given one unit, booted ahead like a recycled one; the worker's shared process waits, idle, until it is done.
- **`--retry-isolated N`**: a test that failed beside others runs again in a process of its own, up to N times; the last
  attempt wins, marked as a group's is ([parallel.md](parallel.md), "Groups"). Retries go in the queue as they come, so
  they run beside the rest of the suite.
- **`--shards N --shard I`**: this machine's share, in whole units, by measured time (by count without `--timings`). The
  suite is cut for the shares in a way that depends on N and not on `--workers` or `--recycle-tests`, so machines of different
  sizes can share a suite; each then cuts its own share again for its workers. Remembered times are not used here. Give every machine the same `--timings` file,
  filters, `--group-size`, `--group-seconds` and `--isolate-classes`: with different ones tests can be in two shares or in none.
- `--affected-by`, `--test-timeout`, `--bundles`, `--record`, `--record-deps`, `--coverage`, `-e class|notClass|package|
  notPackage|annotation|notAnnotation`, `--grant-permissions` and the options after `--` work as without workers.
- Refused, with the reason: `--isolate`, `-j`, `--reap-early`, `--exit-marks`, `--run-ignored`, `--order`, `--shards`
  without `--shard`, `-e log`, `-e apksimOrder`.

## When a process ends early

A crash, an exit (`System.exit`, a native abort), a `Timeout` the watchdog has to enforce, or a hang past
`--test-timeout` costs the test that was running: it fails with the exit status (or the hung threads' stacks) and the
end of the process's stderr. Results already reported stay. The unit's tests that had not started go back to the head of the
queue, and the worker goes on in a new process. A process that dies with no test running (while it waits, at start-up, at exit)
fails the run with a `(run)` entry naming the worker, though its tests may pass elsewhere, as it does in a one-process run.

Tests are reported failed as "not run" when two processes were given them and neither started one; when process after process
(more than `--workers`, at least 3) ends in the same class with no result, for the rest of that class (an exit in its
`@BeforeClass`); and when that happens in as many classes in a row, for the rest of the suite. If instrument.py cannot start a
process, the first ones included (the machine is out of processes or files), the units being run are finished, a `(run)` entry has the error, and the tests
left are "not run": the report is still written. A process that only could not be booted ahead is started when it is needed.

## Which worker ran a test

Each test's JUnit entry has `apksim.worker` (1 to N), `apksim.worker_process` (which of that worker's processes),
`apksim.worker_unit` (the process that lists the suite counts that as its first, so its tests start at 2) and `apksim.worker_position` (the test's place among all that ran in that process, from 1). A retried test
keeps the place of its first attempt.

Two more properties are there only where the figure says something about the test:

- **`apksim.cpu_seconds`** is an average, not a measurement of one test: its unit's CPU time (as the process itself counts
  it) divided over the unit's tests, plus an even share of what the process used outside its units: the boot, the app's start,
  the suite's listing (and on a machine's first run the caches' fill), the exit (from the `wait4` that reaps it). A unit in which the process ended has all the process used
  since the unit before. A retried test's attempts are added up. The entries add up to the CPU of every process that ran a test;
  the run's own figure also has the processes booted ahead that no test got, and units whose process ended before any of their tests started. `--group-size 1` gives each test its own.
- **`apksim.peak_rss_mb`** is a whole process's peak, so only a test that had a process to itself has it: an
  `--isolate-classes` test, or a retried one (its retry's). For the others it would be the peak of whatever ran before them.

Neither is there with `--apksim "docker ..."`, or for a process whose CPU time is not known.

## What bounded the run

Every run ends by saying so ([parallel.md](parallel.md#what-bounded-a-run)); for `--workers N` the slots are the N workers.
A worker's slot is busy from its process's first unit (a process booting then included) to that process's exit, and passes to
the next process at once when one is recycled: the old one's teardown is in the CPU and memory, not in the slots. While an isolated test or a retry has its own process, the slot is that one's. The listing, with
the caches' fill it waits for, is a turn of the first worker's, before any test. Every process is in the CPU and memory once: retries, recycled ones, ones that died or were
killed, and those booted ahead that no unit came for. The memory line counts those waiting and those still ending as well, so with
recycling or isolated classes it can be that of more than N processes; at most N recycled ones end at a time.

That exit is short: a worker, as any test process, ends with `_exit` once its last unit's line, its result and its class
cache are written, without the ~0.4 s the JVM's own exit slept ([perf-plan.md](perf-plan.md), "Test processes, 2026-12-20"): from
its result to its end a worker that ran one class took 0.011-0.015 s, and 0.36-0.39 s with `--jvm -Dapksim.quickExit=false` (4 interleaved
runs each). One that was booted ahead and given no unit is gone in 0.01 s either way. With few long processes that is little (0.4 s a process, side by
side); it counts with `--recycle-tests`, `--isolate-classes` and retries.

A test that fails only after others can be run after the same ones again:

```bash
scripts/instrument.py app.apk app-androidTest.apk --replay-worker junit.xml 'com.example.FooTest#bar'
```

That reads from the failed run's `--xml` what the test's process ran up to it, and runs those units in the same order in one
process (give it the run's other `-e` arguments and options too). A failing test's bundle holds the command and the
tests before it (`worker.txt`), beside `repro.sh`, which runs the test alone. If it passes alone and fails in the replay,
`scripts/flake-hunt.py` finds which earlier test is the cause ([flake-hunt.md](flake-hunt.md)).

## How it works

- **The process** is a pooled one ([test-pool.md](test-pool.md)) that keeps its stdin open: the launcher's
  `--test-worker`, `TestWorker`. It boots what no test decides, then reads units: a line `UNIT <nonce> <number> <length>` and
  that many bytes of `KEY NUL VALUE NUL` pairs, the unit's `-e class`. After each it prints `APKSIM_UNIT: <nonce> <number>
  <CPU ms at its start> <CPU ms at its end>` on a line of its own, in one write. The nonce is new for each process and app code never sees it, so nothing a
  test prints can end a unit. stdin's end ends the run; that is also what happens if instrument.py is killed.
- **One JUnit run spans the process's life**, its children arriving from the queue, rather than a run per unit. The
  suite's run listeners then hear one start and one finish per process, as with a shard, the runner's `onCreate` and
  `newApplication` are asked once, and a class runs as the next class of a one-process run does. With a run per unit a
  report library would open and close its report between any two classes, which no device does. What differs from a
  shard: at `testRunStarted` the run's `Description` holds the first unit only (`testCount` too), since nobody knows yet what
  the process will be given; it grows as units arrive.
- **The first worker lists the suite** before its first unit, so listing costs no process and the others boot meanwhile. With
  more than one worker it also fills the APKs' caches as it boots (`--prepare on`, the default; [parallel.md](parallel.md#a-machines-first-run)):
  on a machine's first run of these APKs no unit is handed out before every class is translated, or 30 s have passed.
- **The startup cache of a pair of APKs** (`APKSIM_TEST_AOT`, [parallel.md](parallel.md)) is used by workers when there is
  one. They leave no class lists for it, so runs with `--workers` alone never build it.
- **instrument.py** (`scripts/workers.py`): a thread per worker takes units from the queue, writes one to its process and
  reads the output up to the unit's end line. The process is told to finish as soon as the queue is empty.

## Measured

The test app's suite (887 tests) on a Mac (M4 Pro, 12 cores), 2026-12-19, three rounds with the arms interleaved and their order
rotated; other sessions kept the load average at 4 to 21, so compare the medians. `--timings` is a `--shards 4` run's XML in both
columns that have it. CPU is every process's user + system time.

| | wall, 3 rounds | median | CPU, median |
|---|---|---|---|
| `--shards 4` | 31.2, 36.0, 32.2 s | 32.2 s | 45 CPU-s |
| **`--workers 4`** | 26.1, 26.2, 26.5 s | 26.2 s | 39 CPU-s |
| `--shards 4 --timings` | 23.3, 24.4, 24.6 s | 24.4 s | 45 CPU-s |
| **`--workers 4 --timings`** (5 runs) | 22.2, 27.1, 24.2, 22.5, 22.5 s | 22.5 s | 40 CPU-s |
| `--shards 6` | 30.2, 30.9, 29.9 s | 30.2 s | 48 CPU-s |
| **`--workers 6`** | 22.4, 24.9, 22.7 s | 22.7 s | 48 CPU-s |
| `--shards 6 --timings` | 17.3, 17.4, 17.6 s | 17.4 s | 48 CPU-s |
| **`--workers 6 --timings`** | 16.1, 16.9, 16.1 s | 16.1 s | 47 CPU-s |
| `--isolate -j 4 --group-size 10 --retry-isolated 1` | 45.9, 50.6, 43.5 s | 45.9 s | 276 CPU-s |

(These tables are from before test processes stopped waiting in the JVM's exit and collecting at each recreated
activity; not measured again since.)

The same four-process arms on a quieter Mac (load average 1 to 4, 2026-12-20, two interleaved runs each):

| | wall | CPU |
|---|---|---|
| `--shards 4` | 30.5, 30.8 s | 39.3, 39.7 CPU-s |
| **`--workers 4`** | 26.1, 26.6 s | 38.0, 39.2 CPU-s |
| `--shards 4 --timings` | 22.5, 23.3 s | 39.8, 41.9 CPU-s |
| **`--workers 4 --timings`** | 22.2, 22.4 s | 38.7, 39.4 CPU-s |

- Against hash shards, workers end sooner with no timings to keep: with four, by 14% on the quiet Mac and 19% on the loaded one; with
  six, by 25% on the loaded one (not measured on the quiet one). What is left at the end is the suite's order: one test waits 10 s of real time (a work request's backoff) and comes late, so the first worker was out of work 6 s (of 4) or 9 s (of 6) before
  the last. With `--timings` that is 0.1 s.
- Against shards that have good timings there is little to gain: 0.6 s of 23 (3%) on the quiet Mac. The 1 to 2 s of the first table are
  within what its load explains, and so is its CPU difference: workers and shards cost the same CPU (1 to 2 s apart, the listing process).
  Timings from the same suite and machine are the best case for shards; workers do not depend on them being right.
- The tests of this suite wait as much as they compute (84 to 93 s of tests for ~45 CPU-seconds), so six processes are far from filling 12 cores.
- `--workers 4 --timings --recycle-tests 100` (two rounds): 12 to 13 processes, 23.6 and 23.3 s and 53 CPU-s, ~13 CPU-seconds more than 4 processes;
  with `--prewarm off` 24.2 and 24.0 s.

Results: no test failed in any of these runs, and each run's XML has the 887 tests once. The skips differ by
mode because some tests check what an earlier test of their class left in the process and skip when it ran elsewhere: one process skips
99, workers the same 99 (100 when a slice boundary or a group of 10 falls between two such tests), shards 105 to 108, since a
shard gets a class's tests piecemeal. A day later one process skipped 101 and two `--workers 4` runs the very same 101; which two
of the 101 are new was not traced.

Not measured: the Linux image (its CI job runs `workers-check.py`), and machines with fewer cores.

Not done: recycling a process after a failure.

## Checks

- `scripts/instrument-check.py`'s `workers*` scenarios (CI, no JVM) play the processes: a crash, a hang, a process that
  dies before its first test or at exit, every process dying, lines that look like a unit's end, recycling, isolated
  classes, retries, class-level failures (a class that cannot run, one that ends every process), a process that cannot be
  started, timings, a machine's share, a replay, Ctrl-C, the refused options, and what a run says bounded it (`workers-account`: each
  process's CPU once, each test's its unit's; `workers-descriptors`: over 100 processes with 128 files open at most; `limits`: the advice); `shares` cuts a suite for machines with different
  `--workers` and checks that each test is in one share.
- `scripts/workers-check.py APP TEST [--apksim CMD --local DIR]` (CI, in the Linux image): the test app's classes give the same
  results in one process and with recycled workers, two tests ending their process on purpose among them; the suite's run
  listener hears one start per process; the failing test fails again in its replay; and `--workers auto` gives those results again on
  a budget (`APKSIM_JOBS`), never holding more slots than it has and none when it is over. `auto-workers` and `jobs-*worker*` in
  `instrument-check.py` are the same without a JVM: recycled and isolated processes on their worker's slot, two runs at once.
