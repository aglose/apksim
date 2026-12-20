# UI test throughput on one machine

The goal is to finish a fixed set of instrumented tests sooner on one Mac or Linux runner. Count all
the tests, check for new skips and retries, and report CPU and memory alongside wall time. Adding
processes can shorten the run while increasing the bill on a shared machine.

## Where to start

Run one suite with `--workers auto`. Use a number when measurements justify it. A plain invocation
still runs in one process. Keep `--isolate` for tests that require fresh process state, or put only
those classes in `--isolate-classes`. Workers share the state that shards share. A change of order
can expose assumptions about a previous test. The [worker guide](workers.md) covers replay.

For a build with several suites, use [one job](parallel.md#runner-recipes) with a shared process
budget. When the build system has to invoke each suite separately, set `APKSIM_JOBS=auto` for each
invocation and share the same directory of locks. Runs on separate machines still use fixed
`--shards N --shard I` and the same timing file on every machine.

## Implementation and evidence, 2026-12-20

| Work | What to check |
|---|---|
| T1, T2. Measurement and reporting | [Throughput](parallel.md#measuring-a-machine) compares configurations in alternating order. Each run reports [what limited it](parallel.md#what-bounded-a-run) and includes the figures in JUnit XML. |
| T3, T4. Process cost | [Profiling](perf-plan.md) separated class loading, GC and exit time. The [CPU comparison](test-cpu-gate.md) runs against an anchor release. Keep it advisory until the spread is understood. |
| S1, S4. Sizing and queues | The [sizing rule](parallel.md#sized-to-the-machine) uses available cores and memory. Four workers came within 10% of the fastest result on all three hosted runners. The new five-worker choice on four cores was between measured configurations and still needs a direct run. |
| S2. Several suites | [#993](https://github.com/aglose/apksim/pull/993) remembers test times. [#996](https://github.com/aglose/apksim/pull/996) orders suites, shares a budget and combines reports. Each suite keeps its own workers and pool. A partial history can inform order but cannot shrink a suite to one worker. |
| S3. Vary concurrency during a run | See the experiment below. Keep the fixed budget for now. |
| W1, W2. Cold caches | [Prepare once](parallel.md#a-machines-first-run) before launching many processes. The large app's first run fell from 21.0 to 16.4 s. The image ships trained. On a Mac, cache the framework startup files for isolated runs, keyed by release and install location. |
| W3. Fresh process state | [#992](https://github.com/aglose/apksim/pull/992) removes class load-ahead by default for tests and adds an opt-in startup cache per APK pair. [#994](https://github.com/aglose/apksim/pull/994) avoids full GC on recreation and shortens exit. These keep the process boundary. A fresh class loader alone would still share native state. |
| W4. Pool priority | [Background priority](test-pool.md) made isolated tests slower on the Mac, 21.3 s against 15.1 s. Keep normal priority. |
| R1, R2. Hosted and dedicated runners | [Runner recipes](parallel.md#runner-recipes) cover hosted and persistent Macs and native Linux images. Compare both Linux architectures when both can run the APK. |

## Varying the process budget

On a 12-core M4 Pro with 24 GB, three simultaneous runs of the test app shared one budget.
Each asked for eight workers with the same timing XML, or eight slots for groups of up to ten tests.
The worker runs excluded the media capture class. Each configuration ran three times with the order
rotated. The prototype used a build from before the faster exit and remembered times changes.

The prototype started at ten slots. While work waited it sampled total host CPU, raised the limit
toward 85% busy after a settling period, and lowered it above 95%. It could reach 24 and never
stopped an active process. A running worker kept its slot. The experiment varied CPU feedback only.
It measured memory but did not predict the next test's memory use.

Medians of the three runs follow. Each worker configuration reported 2,895 tests per run, each
group configuration 1,158. No failures were reported. Other tasks used 1.8 to 3.8 cores on average
during individual runs. The sum of each suite's reported peak can overstate simultaneous memory
because the peaks can occur at different times.

| Mode | Shared slots | Wall | CPU | Sum of suite peaks |
|---|---:|---:|---:|---:|
| Workers | 10 | 30.1 s | 148 s | 9,304 MB |
| Workers | 14 | 25.7 s | 169 s | 10,817 MB |
| Workers | 20 | 24.2 s | 191 s | 12,402 MB |
| Workers | 10–24 by CPU | 24.7 s | 188 s | 12,663 MB |
| Groups | 10 | 36.5 s | 347 s | 5,286 MB |
| Groups | 20 | 36.3 s | 364 s | 7,866 MB |
| Groups | 10–24 by CPU | 40.3 s | 359 s | 5,409 MB |

With workers, the variable budget finished within half a second of 20 fixed slots and used about
as much CPU and memory. Fourteen fixed slots saved 19 CPU-seconds compared with the variable
budget and took one more second. For the CPU-heavy groups, ten fixed slots were already within
0.2 s of twenty. The variable budget took longer than either. Host CPU includes other work and
early startup leaves cores idle even when the next few seconds will fill them. Lowering the limit
then has little effect while all the workers still have tests.

Keep the fixed budget. A future experiment should hold the pool size constant, predict memory and
CPU from each suite's history, and include long real-time waits. The prototype capped spare pooled
processes separately, so its group results describe the complete configuration, not CPU feedback
alone.

## What remains to measure

- Repeat the hosted grid on the same APK pair with the new sizing rule, including five workers on
  four cores. Keep the single-process default until repeated runs of both the test app and a large
  app show the same outcomes, including timeouts. The target for automatic sizing is within 10% of
  the best measured wall time on each machine.
- Test a CPU-bound suite separately from one that spends much of its time waiting. Measure utilization
  during the middle of the run before using 85% busy as a target. The run-wide figure includes the
  listing, cache fill and last test.
- Compare the first and second run of the same APKs on clean runners. The 79-test sample on one Mac
  met the target of a first run within 10% of the second (16.4 and 15.8 s). Verify it on hosted runners.
- On a runner with at least 16 cores, record tests per minute per core and peak private memory.
  Investigate cache locks, disk and memory bandwidth only if throughput per core falls. No such
  runner was measured here.
- Measure a harness that splits over adb devices if one needs that path. Coordinating a queue across
  machines, restoring JVM checkpoints and concurrent tests inside one JVM remain outside this plan.
