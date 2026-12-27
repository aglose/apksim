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
   `instrument.py --help` for `--workers` and `--suites`, and check `throughput.py --help` for `--compare-xml`.
   Releases through 0.99.0 lack the packaged benchmark. If a tool is missing, use a compatible release or keep
   the existing runner and report what is missing.
   Never assume the latest tag contains changes seen on main.
3. Build once. A typical app uses `./gradlew :app:assembleDebug :app:assembleDebugAndroidTest`. Inspect the
   actual outputs under `build/outputs/apk/`. Pass APP.apk then TEST.apk. When a library's test APK instruments
   itself, pass that APK twice. Use the app's JDK, flavors, package filters, fixtures and network setup.
   Run only trusted APKs on persistent hosts. Use disposable hosted runners for untrusted changes.

## Try one job

For GitHub Actions, start with the matching template under
[docs/examples](https://github.com/aglose/apksim/tree/main/docs/examples). Use the files from the pinned tag.
`device-tests.yml` runs one suite and optionally benchmarks it. `parallel-tests.yml` builds once for several suites
on hosted Linux, hosted Mac or a dedicated Mac. For framework-specific setup (Compose, Flutter, React Native) and
other CI platforms (GitLab CI, CircleCI, Bitrise, Codemagic, Buildkite, Azure Pipelines), read the matching
recipes under [docs/recipes](https://github.com/aglose/apksim/tree/main/docs/recipes). Start alongside the current
checks. Adapt the commands for other CI systems. Keep the CI token read-only and protect artifacts containing
screenshots and logs.

Run these examples from a directory containing the APKs. Set `APKSIM_VERSION` to the pinned number without v.
Use a green reference, preserving any existing isolation requirements. The recipes default to one process
per suite. On an Apple Silicon Mac with Python 3, locate the pinned installation via its executable
(set `APKSIM_BIN_PATH` to that file if it is outside PATH):

```bash
binary="${APKSIM_BIN_PATH:-$(command -v apksim)}"
"$binary" --version  # check against APKSIM_VERSION
scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
python3 "$scripts/instrument.py" app.apk test.apk --shards 1 --xml results/reference.xml --bundles results/bundles
```

On Linux, run one container for the job. Persist the timings directory between successful jobs of the same runner
type and version. Keep app data out of the cache.

```bash
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "$image" app.apk test.apk --shards 1 --xml results/reference.xml --bundles results/bundles
```

For several suites, replace `app.apk test.apk --shards 1` with `--suites suites.txt`. Name each suite once.
Start with a reference manifest, then try workers on the longest independent suite.

```text
app: app.apk test.apk --shards 1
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
- For suites that use UiAutomator (especially with `--realtime-clock` or animating screens), check whether
  the pinned release's `apksim --help` lists `--uia classic|engine|adaptive` (added after `0.108.0`; `classic`
  stays the default). Benchmark `classic`, `engine` and `adaptive` on the same APKs and clock (in ephemeral
  Linux Docker, run each round in a fresh container and pool with `--table` so `adaptive` does not reuse
  profiles across rounds; see [compose.md](https://github.com/aglose/apksim/blob/main/docs/recipes/compose.md#adaptive-uiautomator-waits)):

```bash
# Mac (persistent cache; rounds 2-3 measure warm profiles for identical APKs)
python3 "$scripts/throughput.py" app.apk test.apk \
  --arm 'classic=--workers auto -- --uia classic' \
  --arm 'engine=--workers auto -- --uia engine' \
  --arm 'adaptive=--workers auto -- --uia adaptive' \
  --rounds 3 --logs uia-rounds --json uia-times.json
# Linux (fresh container per round to match ephemeral CI, then pool with --table)
for i in 1 2 3; do
  docker run --rm --init -v "$PWD:/work" --entrypoint throughput.py "$image" \
    app.apk test.apk \
    --arm 'classic=--workers auto -- --uia classic' \
    --arm 'engine=--workers auto -- --uia engine' \
    --arm 'adaptive=--workers auto -- --uia adaptive' \
    --rounds 1 --logs "uia-rounds-$i" --json "uia-r$i.json"
done
docker run --rm -v "$PWD:/work" --entrypoint throughput.py "$image" \
  --table uia-r1.json uia-r2.json uia-r3.json --markdown uia-times.md
```

  If the test harness has its own dedicated deadline-based polling helper calling `Thread.sleep(long)` (2–100 ms),
  inspect that method before optionally testing `-- --uia adaptive --jvm -Dapksim.uia.pollMethod=pkg.Class#method`
  (never target fixed-retry-count loops, gesture pacing, intentional delays or checks with side effects; confirm
  the method matched via a direct `apksim --headless --uia adaptive --instrument` run, since `instrument.py` hides
  child stderr on passing runs). Adopt `--uia adaptive` only if it matches the reference XML (using the same clock
  and device flags) across repeats and improves median wall time; keep `classic` otherwise and document that
  dropping `--uia adaptive` reverts it.

## Verify the CI schedule

The benchmark disables remembered times. The single-suite workflow's `verify-auto` and `verify-4` modes
check the actual worker runs. For other jobs, keep the reference XML. Run the same APKs with `--workers auto`
or the winning count on the target suites. Keep order-sensitive suites on `--shards 1`. Start with an empty
`APKSIM_TIMINGS` directory, then reuse it for three repeats. Save each report separately. Require each
command to succeed, then compare all four reports. For multiple suites compare merged reports with the same
suite names. From the APK directory:

```bash
# Mac
python3 "$scripts/throughput.py" --compare-xml results/reference.xml results/fresh.xml results/repeat1.xml results/repeat2.xml results/repeat3.xml
# Linux
docker run --rm -v "$PWD:/work" --entrypoint throughput.py "$image" --compare-xml \
  results/reference.xml results/fresh.xml results/repeat1.xml results/repeat2.xml results/repeat3.xml
```

Reject a mismatch, including changed skips or multiplicity. Compare median wall time, range, CPU and memory.
Leave the fastest verified command, pinned version, runner, timings cache, report paths and before/after
measurements in the app's CI docs. State which checks need a device and how to revert to the previous schedule.
