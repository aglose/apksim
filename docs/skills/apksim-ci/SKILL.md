---
name: apksim-ci
description: Set up or speed up Android instrumented tests with aglose/apksim on Apple Silicon or Linux CI. Use for androidTest, KMP androidDeviceTest, Compose, Espresso or UiAutomator, worker tuning and JUnit reports.
---

# Adopt apksim in an Android project

Work in the app repository. Find the fastest reliable schedule on its runner and leave a reproducible CI job.
Use the project's existing build, test selection and reporting conventions. Keep device checks that need real
hardware or system behavior outside apksim's coverage.

## Discover the workload

1. Read the CI definition, Gradle wrapper, modules, variants, test runner arguments, orchestrator settings,
   timeouts and existing JUnit reports. Record the baseline test identities (suite, class and method, including
   multiplicity), skips, failures, retries, wall time, CPU and memory where available. Separate build and setup
   time from tests. Use an existing green run on the same revision if available.
2. Pin a published [apksim release](https://github.com/aglose/apksim/releases) by version. Check the installed
   `instrument.py --help` for `--workers` and `--suites`, and run `throughput.py --machine`. For older releases
   missing these tools, use a compatible release or keep the existing runner and report what is missing.
   Never assume the latest tag contains changes seen on main.
3. Build once. A typical app uses `./gradlew :app:assembleDebug :app:assembleDebugAndroidTest`. Inspect the
   actual outputs under `build/outputs/apk/`. Pass APP.apk then TEST.apk. When a library's test APK instruments
   itself, pass that APK twice. Use the app's JDK, flavors, package filters, fixtures and network setup.
   Run only trusted APKs on persistent hosts. Use disposable hosted runners for untrusted changes.

## Try one job

For GitHub Actions, start with the matching template under
[docs/examples](https://github.com/aglose/apksim/tree/main/docs/examples). Use the files from the pinned tag.
`device-tests.yml` runs one suite and optionally benchmarks it. `parallel-tests.yml` builds once for several suites
on hosted Linux, hosted Mac or a dedicated Mac. Start alongside the current checks. Adapt the commands for
other CI systems. Keep the CI token read-only and protect artifacts containing screenshots and logs.

Run these examples from a directory containing the APKs. Set `APKSIM_VERSION` to the pinned number without v.
On an Apple Silicon Mac with the default install.sh layout and Python 3:

```bash
scripts="$HOME/.local/share/apksim/$APKSIM_VERSION/scripts"
python3 "$scripts/instrument.py" app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles
```

On Linux, run one container for the job. Persist the timings directory between successful jobs of the same runner
type and version. Keep app data out of the cache.

```bash
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "$image" app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles
```

For several suites, replace `app.apk test.apk --workers auto` with `--suites suites.txt`. Name each suite once.
For example, if core tests need their original order:

```text
app: app.apk test.apk --workers auto
core: core.apk core.apk --shards 1
```

Let the suites share one process budget. For independent invocations sharing the same Mac account and state
folder, set `APKSIM_JOBS=auto` on each. Keep existing per-test isolation where required (`--isolate -j auto`).
Save reports even on failure. Publish only the primary XML to the JUnit reader. Propagate the test command's
exit code. A benchmark's exit code alone cannot tell you whether the tests passed.

## Measure before choosing

On the target runner, measure the longest suite first. Use the same APKs, filters and runner limits.
Put the reference schedule first. For an existing two-shard job, for example, use
`--arms 'shards-2 one workers-4 workers-auto'`. The examples below use one process as the reference.

```bash
# Mac
python3 "$scripts/throughput.py" app.apk test.apk --arms 'one workers-4 workers-auto' --rounds 3 --logs rounds --json times.json
# Linux
docker run --rm --init -v "$PWD:/work" --entrypoint throughput.py "$image" \
  app.apk test.apk --arms 'one workers-4 workers-auto' --rounds 3 --logs rounds --json times.json
```

- Compare each round's XML to the baseline by test identity and outcome. Reject missing or duplicated cases,
  new skips, failures, hangs or hidden retries. If a suite breaks when reordered, try `--shards 1` for it alone,
  investigate state leaks and keep parallelism in independent suites. Never drop tests to improve the score.
- Read the runner's `limit` line. Try more workers if cores sit idle with queued work, fewer under memory or CPU
  pressure. When one test dominates, inspect its waits. Keep real-time assertions intact.
- The benchmark disables remembered times. Confirm the winning configuration with ordinary `instrument.py` runs
  of the whole workload, once fresh and at least three times with timing history. Compare median wall time,
  range, CPU and memory. Prefer the fastest configuration that preserves results within the runner's budget.
- Leave the exact command, pinned version, runner, timings cache, report paths and before/after measurements
  in the app's CI docs. State which checks still need a device and how to revert to the previous schedule.
