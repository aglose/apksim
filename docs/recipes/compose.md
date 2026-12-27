# CI recipe: Jetpack Compose, Android Views & KMP apps

Use this recipe to onboard a native Android (Jetpack Compose or Views) or Kotlin Multiplatform (`androidDeviceTest`)
project onto apksim in CI.

Pair this guide with your CI platform recipe:
[GitHub Actions](github-actions.md) · [GitLab CI](gitlab-ci.md) · [CircleCI](circleci.md) ·
[Bitrise / Codemagic / Buildkite / Azure](other-ci.md).

## Agent onboarding checklist

1. Inspect `build.gradle(.kts)`, `settings.gradle(.kts)`, and existing CI workflows for JDK version, product
   flavors, Gradle test tasks, `testInstrumentationRunnerArguments`, AndroidX Test Orchestrator usage, and
   existing JUnit XML reports.
2. Pin a published apksim release (`APKSIM_VERSION`, `>= 0.105.0`, no leading `v`).
3. Build the app and test APKs once (`./gradlew :app:assembleDebug :app:assembleDebugAndroidTest`, plus any
   library `:module:assembleDebugAndroidTest` tasks) and stage them into an `apks/` directory.
4. Run `apksim compat apks/app.apk` on the target runner architecture to surface missing ABIs, Play Services
   calls, or ignored manifest declarations before running tests.
5. Start with a single-process reference run (`--shards 1`, or `--isolate -j auto` if the project already
   requires AndroidX Test Orchestrator `clearPackageData`). Confirm test names, counts, skips, and outcomes
   match the existing emulator job.
6. Benchmark candidate worker schedules with `throughput.py`, verify XML equivalence across repeats with
   `throughput.py --compare-xml`, then adopt the fastest verified schedule (`--workers auto`, `--workers N`,
   or `--suites suites.txt`).
7. Keep device checks that measure real hardware, ART startup time, or Google Play Services on an emulator.

## 1. Build and stage the APKs

```bash
# App + app androidTest APK
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest

# Optional: KMP or Android library device-test APK (instruments itself)
./gradlew :shared:assembleDebugAndroidTest

mkdir -p apks
cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
# Optional library test APK:
cp shared/build/outputs/apk/androidTest/debug/shared-debug-androidTest.apk apks/shared-test.apk
```

- **Order matters:** `instrument.py` takes `APP.apk TEST.apk` (app first, test second). Note that the raw
  `apksim --instrument TEST.apk APP.apk` flag takes the test APK right after `--instrument`.
- **Self-instrumenting library / KMP `androidDeviceTest` APKs:** pass the same test APK twice
  (`shared-test.apk shared-test.apk`).
- **Large projects on cold CI runners:** if Gradle thrashes on a 4 GB heap, pass `-Dorg.gradle.jvmargs=-Xmx8g`
  (or match the runner's RAM).

## 2. Preflight compatibility check

Run `apksim compat` on the staged APK before the first test run:

```bash
# Linux Docker
docker run --rm -v "$PWD/apks:/work" "ghcr.io/aglose/apksim:$APKSIM_VERSION" compat app.apk

# Apple Silicon Mac
apksim compat apks/app.apk
```

Add `--json` to parse findings programmatically. Check for:
- Missing `x86_64` libraries on x86_64 Linux runners (switch to an `arm64` runner or add `x86_64` to `abiFilters`).
- 4 KB-aligned native libraries on macOS (rebuild with NDK r27+, or pass `-- --move-shared-data` / `-- --skip-library NAME`).
- Google Play Services references (must be faked/guarded in tests).

## 3. Run instrumented tests (`instrument.py`)

### Step A — Reference run (establish baseline outcomes)

```bash
# Linux Docker (single container per job; --init reaps child processes)
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=off \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app.apk test.apk --shards 1 --xml results/reference.xml --bundles results/bundles \
  --test-timeout 600 --grant-permissions

# Apple Silicon Mac
binary="${APKSIM_BIN_PATH:-$(command -v apksim)}"
scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
APKSIM_TIMINGS=off python3 "$scripts/instrument.py" \
  apks/app.apk apks/test.apk --shards 1 --xml apks/results/reference.xml --bundles apks/results/bundles \
  --test-timeout 600 --grant-permissions
```

### Step B — Benchmark and verify workers

Compare one process, four workers, six workers, and automatic sizing on the actual target runner:

```bash
# Linux Docker
docker run --rm --init -v "$PWD/apks:/work" \
  --entrypoint throughput.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app.apk test.apk --arms 'one workers-4 workers-auto workers-6' --rounds 3 \
  --json results/times.json --markdown results/times.md --logs results/rounds
```

After every `instrument.py` run, read the `what bounded this run:` block at the bottom of stderr (also stored
as `apksim.run.limit`, `apksim.run.cores_busy`, `apksim.run.tail_seconds`, and `apksim.run.floor_seconds` in
the JUnit XML):
- `too few slots` (`slots`): cores sat idle — try the suggested `--workers N` (for example 6 on a 4-core
  runner with I/O-heavy or waiting tests).
- `CPU-bound` (`cpu`): cores were saturated — avoid adding workers, and prefer `--workers` over `--isolate`.
- `waiting for the longest test` (`longest-test`): one slow test sets the wall-time floor — optimize or split
  that test rather than adding machines.
- `waiting for the longest shard` / `tail`: persist `APKSIM_TIMINGS` (or pass `--timings timings.xml` across
  matrix jobs) so the longest classes start first.

Verify that `--workers auto` (with persisted timings) produces identical test names, counts, skips, and
outcomes across a fresh run and three timed repeats:

```bash
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
for run in fresh repeat1 repeat2 junit; do
  docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
    --entrypoint instrument.py "$image" \
    app.apk test.apk --workers auto --xml "results/$run.xml" --bundles "results/bundles/$run" \
    --test-timeout 600 --grant-permissions
done
docker run --rm -v "$PWD/apks:/work" --entrypoint throughput.py "$image" \
  --compare-xml results/reference.xml results/fresh.xml results/repeat1.xml results/repeat2.xml results/junit.xml
```

### Step C — Production CI schedule

Once verified, run the winning schedule with persisted timings:

```bash
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
  --test-timeout 600 --grant-permissions \
  -- --timezone UTC --bundles-redact 'Bearer [A-Za-z0-9._-]+'
```

### Multi-module and KMP suites (`--suites`)

When a repository has several test APKs (app UI tests, KMP `shared-androidTest.apk`, feature modules), run
them under one shared CPU and memory budget with `--suites`:

```text
# apks/suites.txt
app: app.apk test.apk --workers auto --grant-permissions
shared: shared-test.apk shared-test.apk --workers auto
# Keep order-sensitive or stateful suites isolated or single-process:
e2e: app.apk e2e-test.apk --isolate -j auto --test-timeout 180
```

```bash
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  --suites suites.txt --xml results/all.xml --bundles results/bundles
```

Publish **only** `results/all.xml` to your CI JUnit reader (individual per-suite XMLs are placed under
`results/all/` so globbing `results/*.xml` does not double-count them).

### Isolation, sharding, coverage, and affected tests

| Need | Exact `instrument.py` flags |
|---|---|
| Fastest default on one runner | `--workers auto` with persisted `APKSIM_TIMINGS` (and `--prepare on`, the default) |
| Keep specific stateful classes isolated without paying blanket `--isolate` (~9× CPU) | `--workers auto --isolate-classes CheckoutTest --isolate-classes AuthFlowTest --retry-isolated 1` |
| Long suites with growing statics/memory | `--workers auto --recycle-tests 200 --retry-isolated 1` |
| Full AndroidX Test Orchestrator isolation (`clearPackageData`) | `--isolate -j auto` (pre-warms `2 × -j` processes automatically; on persistent Macs add `APKSIM_TEST_AOT=32` for 5–16% less CPU) |
| Filter by package, class, or annotation | `-e package com.example.ui` · `-e notAnnotation androidx.test.filters.LargeTest` |
| Multi-machine CI matrix (0-based shard index `I` of `N`) | `--workers auto --shards N --shard I --timings timings.xml` (pass identical `timings.xml` from `main`, filters, and `--group-size` to every matrix job for time-balanced shards) |
| JaCoCo / LCOV / HTML coverage without rebuilding | `--coverage results/cov --source-prefix app/src/main/java/` (add `--mapping mapping.txt` for R8 builds) |
| Highest PR throughput: run only tests affected by changed files | On `main`: `--record-deps deps.json.gz --xml timings.xml`. On PRs: generate `git diff --name-only origin/main...HEAD > changed.txt` on the host, mount the repo root at `/work`, and pass `--affected-by apks/deps.json.gz --changed @changed.txt --repo /work --ignore '*.md' --ignore '*/src/test/*' --timings apks/timings.xml --workers auto` (on macOS with `git` installed, `--diff origin/main...HEAD` works directly) |
| Record video of failing tests | `--record failed --record-dir results/bundles` |
| Opt-in adaptive UiAutomator waits (experimental, releases after `0.108.0`) | `-- --uia adaptive` (add `--realtime-clock` if the suite uses wall-clock waits; see [Adaptive UiAutomator waits](#adaptive-uiautomator-waits)) |

### Adaptive UiAutomator waits

`--uia classic` remains the default. For suites that use **UiAutomator** (`androidx.test.uiautomator`) —
especially with `--realtime-clock` or on continuously animating screens — or suites with a dedicated custom
polling helper, you can benchmark and opt into `--uia adaptive` (experimental, available in releases after
`0.108.0`; see [docs/uiautomator-engine.md](../uiautomator-engine.md#adaptive-waits)).

1. **Confirm your pinned release supports `--uia adaptive`** (never assume an older pinned tag has it):

```bash
# Linux Docker
docker run --rm "ghcr.io/aglose/apksim:$APKSIM_VERSION" --help | grep -q -- '--uia .*adaptive'

# Apple Silicon Mac
apksim --help | grep -q -- '--uia .*adaptive'
```

2. **Benchmark `classic`, `engine`, and `adaptive` on the target runner** using identical APKs, filters, and
   clock mode (append `--realtime-clock` after the final `--` if the suite requires real time). Because
   ephemeral `docker run --rm` CI jobs start without saved `uia-v1-*` profiles, run each Linux Docker round
   in its own fresh container (`--rounds 1`) and pool them with `throughput.py --table` so the median reflects
   cold-profile CI runs rather than rounds 2–3 reusing round 1's profiles:

```bash
# Linux Docker (one fresh container per round, then pool results)
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
for i in 1 2 3; do
  docker run --rm --init -v "$PWD/apks:/work" \
    --entrypoint throughput.py "$image" \
    app.apk test.apk \
    --arm 'classic=--workers auto -- --uia classic' \
    --arm 'engine=--workers auto -- --uia engine' \
    --arm 'adaptive=--workers auto -- --uia adaptive' \
    --rounds 1 --json "results/uia-r$i.json" --logs "results/uia-rounds-$i" \
    -- --grant-permissions -- --timezone UTC
done
docker run --rm -v "$PWD/apks:/work" --entrypoint throughput.py "$image" \
  --table results/uia-r1.json results/uia-r2.json results/uia-r3.json \
  --markdown results/uia-times.md

# Apple Silicon Mac (persistent cache; measures warm profiles on rounds 2-3 for identical APKs)
python3 "$scripts/throughput.py" apks/app.apk apks/test.apk \
  --arm 'classic=--workers auto -- --uia classic' \
  --arm 'engine=--workers auto -- --uia engine' \
  --arm 'adaptive=--workers auto -- --uia adaptive' \
  --rounds 3 --json apks/results/uia-times.json --markdown apks/results/uia-times.md --logs apks/results/uia-rounds \
  -- --grant-permissions -- --timezone UTC
```

3. **Verify exact XML equivalence and inspect adaptive diagnostics before adopting.** Run a fresh pass and
   repeats with `-- --uia adaptive`, passing the **same** clock and device flags (including `--realtime-clock`
   if used) to both `results/reference.xml` (Step A) and every adaptive run, then compare every report against
   `results/reference.xml`:

```bash
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
for run in uia-fresh uia-repeat1 uia-repeat2; do
  docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
    --entrypoint instrument.py "$image" \
    app.apk test.apk --workers auto --xml "results/$run.xml" --bundles "results/bundles/$run" \
    --test-timeout 600 --grant-permissions -- --uia adaptive --timezone UTC
done
docker run --rm -v "$PWD/apks:/work" --entrypoint throughput.py "$image" \
  --compare-xml results/reference.xml results/uia-fresh.xml results/uia-repeat1.xml results/uia-repeat2.xml
```

   Note that `instrument.py` suppresses child stderr on successful runs. To inspect the `[apksim] uia adaptive:`
   and `[apksim] uia engine:` summary lines (or confirm a custom `pollMethod` matched), run one target test
   class directly with `apksim --headless --uia adaptive --instrument`:

```bash
# Linux Docker (direct apksim run prints the [apksim] uia adaptive: summary on stderr)
docker run --rm --init -v "$PWD/apks:/work" "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  --headless --uia adaptive --permissions grant --timezone UTC \
  --instrument test.apk -e class com.example.UiFlowTest app.apk
```

   Keep `--uia adaptive` only when every run matches `reference.xml` (same test identities, counts, skips,
   and outcomes) and median wall time measurably improves. Pure Compose/Espresso suites that rarely call
   UiAutomator usually see no benefit — leave them on default `classic`. To revert at any time, drop
   `--uia adaptive`.

4. **Enable selectively in `--suites`** when only some test APKs use UiAutomator:

```text
# apks/suites.txt
app: app.apk test.apk --workers auto --grant-permissions
e2e: app.apk e2e-test.apk --workers auto --grant-permissions -- --uia adaptive --realtime-clock
```

5. **Optional custom polling helper (`-Dapksim.uia.pollMethod`).** If your test harness has its own
   deadline-based retry loop calling `Thread.sleep(long)` (2–100 ms) on each miss, you can test targeting
   that single method alongside `--uia adaptive`:

```bash
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
  --test-timeout 600 --grant-permissions \
  -- --uia adaptive --jvm -Dapksim.uia.pollMethod=com.example.TestDriver#awaitReady --timezone UTC
```

   Inspect the helper before enabling this: use it **only** for a dedicated condition-polling method with a
   time deadline (matches Kotlin value-class mangled suffixes too). Never target fixed-retry-count loops,
   gesture pacing, intentional delays, or retry checks with side effects. Verify the method name matched with
   a direct `apksim --headless --uia adaptive --jvm -Dapksim.uia.pollMethod=... --instrument test.apk -e class ... app.apk`
   run (which prints `[apksim] uia poll method: N sleeps, N ms trimmed` on stderr). Measure suite wall time
   separately — the reported milliseconds count requested-sleep reductions, not wall-time savings.

6. **Learned profile cache behavior in CI.** `--uia adaptive` stores bounded 512-byte confidence files
   (`uia-v1-*`, confidence levels only — no UI text, selectors, or secrets) **per test** in the app's APK
   cache keyed by the app and test APK content hashes, test name, qualifiers, and clock mode. A rebuilt APK
   automatically starts fresh and a failing test drops its profile. Ephemeral `docker run --rm` CI jobs start
   cold and learn within each test (reusing a profile inside the job only if the same test runs again in that
   container, such as via `--retry-isolated`); persistent runners (such as self-hosted Apple Silicon Macs)
   reuse profiles across repeated runs of identical APKs. Keep following the rule never to cache `cache/data`
   or the full state folder across CI jobs.

## 4. Compose-specific flags and gotchas

- **Extra apksim flags go after `--`:** pass simulator options such as `-- --device tablet --timezone UTC --locale en-US`.
- **Simulated vs. wall clock (`--realtime-clock`):** by default, test runs use Robolectric's simulated clock
  (skipping idle time). If a Compose test or UiAutomator wait relies on wall-clock delays/timeouts, pass
  `-- --realtime-clock` (and `--precise-waits auto` is on by default for noisy VM runners).
- **Do not override `Build.FINGERPRINT` in Compose tests:** setting `--build FINGERPRINT=...` to a real
  device fingerprint causes Compose's test rule to wait for hardware draw passes that never arrive.
- **Mockito on Android:** `--mock-maker auto` (the default) automatically swaps ART mock makers
  (`mockito-android` / `dexmaker`) for Mockito's JVM subclass maker.
- **Offscreen GLES:** enabled by default in `--instrument` runs (ANGLE/Metal on macOS, Mesa on Linux).
  In test runs, `TextureView` receives GLES frames; `SurfaceView` and `GLSurfaceView` get no surface under
  `--instrument` (use a running launch with `--gles on` for `GLSurfaceView` visual checks).
- **One process per app:** components declared with `android:process=":remote"` run in the main process, and
  content providers declared in another process are not created.

## 5. Golden screenshots (`snapshot.py`) and Maestro

For visual regression testing of Compose screens across device sizes, dark mode, locales, and font scales,
define `snapshots/spec.json` (see [docs/snapshots.md](../snapshots.md)) and run `snapshot.py` in the Linux
Docker image so goldens stay deterministic across machines:

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint snapshot.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  snapshots/spec.json --apk apks/app.apk -j 4 --out results/snapshots
```

`snapshot.py` automatically passes `--headless --snapshot --fresh --anim-scale 0` (CPU rasterization,
non-blinking text carets, fixed `--clock` and `--timezone` from the spec). Raise `-j N` on runners with
more than 8 cores (the default caps at 4).

For YAML-based E2E flows with Maestro (`apksim maestro`), see [adb-device.md](../../website/docs/adb-device.md#maestro)
and the derived Docker image in [github-actions.md](github-actions.md#4-maestro-in-ci).

## Platform examples

### GitHub Actions (Linux, single suite with workers & timings cache)

```yaml
name: Compose device tests
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

env:
  APKSIM_VERSION: '0.108.0'

jobs:
  android-tests:
    runs-on: ubuntu-24.04
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
          cache: gradle
      - name: Build APKs
        run: |
          ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
          mkdir -p apks
          cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
          cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
      - uses: actions/cache@v4
        with:
          path: apks/timings
          key: apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-${{ github.run_id }}
          restore-keys: |
            apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-
      - name: Preflight and run tests on apksim
        working-directory: apks
        run: |
          image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
          docker run --rm -v "$PWD:/work" "$image" compat app.apk
          docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings \
            --entrypoint instrument.py "$image" \
            app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
            --test-timeout 600 --grant-permissions -- --timezone UTC
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: compose-test-results
          path: apks/results/
          retention-days: 7
```

For GitLab CI, CircleCI, Bitrise, Codemagic, Buildkite, Azure Pipelines, and macOS runners, see the
platform recipes in [docs/recipes/README.md](README.md#by-ci-platform).
