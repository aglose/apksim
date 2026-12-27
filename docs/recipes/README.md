# apksim CI recipes

Ready-to-use CI recipes for running and testing **Jetpack Compose / Android**, **Flutter**, and
**React Native / Expo** APKs with [apksim](https://apksim.dev/latest/) across **GitHub Actions**,
**GitLab CI**, **CircleCI**, **Bitrise**, **Codemagic**, **Buildkite**, and **Azure Pipelines** —
no Android emulator and no KVM required.

Every recipe uses verified CLI flags, preserves test exit codes, uploads diagnostics on failure, and is
structured so a coding agent can follow it end-to-end in an app repository.

## Give this to your coding agent

Point your agent directly at the framework and platform recipes that match your project:

> Set up aglose/apksim in this repository's CI using:
> - Index: https://raw.githubusercontent.com/aglose/apksim/main/docs/recipes/README.md
> - Framework recipe: https://raw.githubusercontent.com/aglose/apksim/main/docs/recipes/compose.md (or `flutter.md` / `react-native.md`)
> - Platform recipe: https://raw.githubusercontent.com/aglose/apksim/main/docs/recipes/github-actions.md (or `gitlab-ci.md` / `circleci.md` / `other-ci.md`)
>
> Inspect our build, test suites, and CI config. Pin a published apksim release, run `apksim compat`
> on our APK, verify the tests pass with the same outcomes as before, and leave a reproducible CI job
> with JUnit XML and failure artifacts.

Replace `main` with a release tag (for example `v0.108.0`) to pin the instructions to a specific release.

## Pick your recipes

### By app framework

| Framework | Recipe | Primary test workflows | Build requirements for CI |
|---|---|---|---|
| **Jetpack Compose, Android Views & KMP** | [compose.md](compose.md) | `instrument.py` (`androidTest` / `androidDeviceTest`), `snapshot.py`, `apksim maestro`, `journey.py` | Standard debug + `androidTest` APKs (`assembleDebug`, `assembleDebugAndroidTest`). Self-instrumenting KMP/library APKs are passed twice. |
| **Flutter** | [flutter.md](flutter.md) | Smoke launch (`--exit-after-first-frame`), `journey.py`, `apksim maestro`, `snapshot.py`, Patrol/`androidTest` (`instrument.py`) | Release AOT APK matching runner CPU: `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64`. macOS runners also need `apksim gles install --accept-licence`. |
| **React Native & Expo** | [react-native.md](react-native.md) | `apksim maestro`, `journey.py`, smoke launch, `snapshot.py`, native-module `instrument.py` | Hermes APK with the JS bundle embedded (release build or debug with `bundleInDebug=true`, no Metro server) matching runner CPU ABI. |

### By CI platform

| CI platform | Recipe | Supported runners |
|---|---|---|
| **GitHub Actions** | [github-actions.md](github-actions.md) | `ubuntu-24.04` (x86_64), `ubuntu-24.04-arm` (arm64), `macos-15` (Apple Silicon), self-hosted Apple Silicon |
| **GitLab CI** | [gitlab-ci.md](gitlab-ci.md) | Docker executor (x86_64 or arm64) with `entrypoint: [""]`, macOS Apple Silicon runner |
| **CircleCI** | [circleci.md](circleci.md) | Docker executor (x86_64 or arm64), `macos` Apple Silicon resource class |
| **Bitrise, Codemagic, Buildkite, Azure & generic** | [other-ci.md](other-ci.md) | Portable Docker (`--rm --init`) and Apple Silicon macOS scripts + per-platform templates |

See also: [CI quick start](../ci-quickstart.md) · [standalone `apksim-ci` skill](../skills/apksim-ci/SKILL.md) ·
[ready-to-copy GitHub Actions YAML](../examples/) · [Linux Docker image reference](../linux-docker.md).

## Universal rules (follow on every platform)

1. **Pin a published release version.** Choose a [release](https://github.com/aglose/apksim/releases)
   `>= 0.105.0` (includes Flutter release support, `apksim compat`, `apksim maestro`, `instrument.py --workers`
   and `--suites`, and `throughput.py`). Set `APKSIM_VERSION` to the version **without** the leading `v`
   (for example `0.108.0`). Never use `:latest` in CI: a new release can change bytecode translation or output.
2. **Match APK native libraries to the runner CPU.**
   - `x86_64` Linux runners need `lib/x86_64/*.so` in the APK.
   - `arm64` Linux runners and Apple Silicon Macs need `lib/arm64-v8a/*.so` (16 KB page-aligned on macOS;
     4 KB pre-NDK r27 libraries may need `--move-shared-data` or `--skip-library NAME` on macOS).
   - Pure Kotlin/Java APKs with no native libraries run on either architecture.
   - When both ABIs exist and per-minute runner rates are equal, x86_64 Linux is slightly faster than arm64 Linux.
3. **Run `apksim compat` first.** Before debugging a failed launch or test run, run `apksim compat app.apk`
   (add `--json` for machine-readable output). It inspects ABI coverage, 16 KB page alignment, missing native
   symbols, split completeness, ignored manifest flags, and missing/simulated services without launching the app.
4. **Always pass `--init` to `docker run`.** Run one container per job (`--rm --init -v "$PWD:/work"`) so
   the image's init process reaps test workers and all workers share the container's translated class cache.
5. **Know the macOS vs. Linux flag differences.**
   - Offline isolation: pass `--network none` to `docker run` on Linux; pass `--no-network` to `apksim` on macOS
     (`--no-network` is macOS-only).
   - Flutter / native OpenGL ES: the Linux image ships Mesa out of the box; Apple Silicon Macs without the
     Android SDK emulator need `apksim gles install --accept-licence` once per runner (after reading ANGLE's
     and the Android SDK's licences).
   - WebView: works on Apple Silicon Macs (WKWebView) and in the Linux image (WebKitGTK); stays blank only in
     `apksim beam` or a Linux image built with `--build-arg ENABLE_WEBVIEW=0`.
   - Golden screenshots (`snapshot.py`): record and compare goldens in the **same Linux Docker image and CPU
     architecture** used in CI.
6. **Cache only timings (and Mac startup cache for `--isolate`).**
   - Persist `timings/` (`APKSIM_TIMINGS=/work/timings` in Docker) keyed by runner OS, arch, and `APKSIM_VERSION`.
   - On macOS runners using `--isolate`, optionally cache the four startup-cache files under
     `~/Library/Application Support/apksim/` (`app.aot`, `app.aot.root`, `app.aot.release`, `cache/framework`).
   - **Never** cache app data (`cache/data`) or the full state folder between jobs. (Opt-in `--uia adaptive`
     stores bounded 512-byte confidence files per test in the APK cache keyed by app/test APK content hash,
     test name, qualifiers, and clock mode; ephemeral containers start cold and learn within each test, while
     persistent runners reuse profiles across identical APKs and new builds never inherit stale profiles.)
7. **Always propagate exit codes and upload artifacts on failure.** Keep the exit code of `apksim`,
   `instrument.py`, `journey.py`, `snapshot.py`, or `apksim maestro`. Upload JUnit XML, screenshots, and
   `--bundles` even when the test step fails, and keep failure bundles private (use `-- --bundles-redact REGEX`
   to scrub tokens from text logs).

## Maximum throughput checklist

To get the highest CI UI test throughput per runner dollar:

1. **Use `--workers auto` + persisted `APKSIM_TIMINGS` (not static `--shards` or blanket `--isolate`).**
   Dynamic workers pull classes from a shared queue and start the longest units first from remembered times
   (cutting tail idle time to ~0.1 s). Blanket `--isolate` costs ~9× the CPU of workers; keep `--workers auto`
   and isolate only stateful classes with `--isolate-classes REGEX --retry-isolated 1`.
2. **Run one container per job (`--rm --init`) so `--prepare on` translates classes once.**
   `instrument.py` pre-translates both APKs across two-thirds of available cores before workers start, cutting
   cold-cache overhead from ~33% to ~4%. For parallel `journey.py` or multi-container `apksim maestro` runs,
   run `apksim --prepare app.apk` once first.
3. **Group multiple test APKs under `--suites suites.txt`.**
   One `instrument.py --suites` run schedules the longest suite first under one CPU/memory budget instead of
   oversubscribing cores. If your build tool invokes suites separately on one host, set `APKSIM_JOBS=auto`
   on every invocation so they share one process budget.
4. **Benchmark and read the `what bounded this run:` summary.**
   Every `instrument.py` run prints its bottleneck (`limit`: `slots`, `cpu`, `memory`, `longest-test`, `tail`,
   or `budget`) and writes `apksim.run.*` properties to JUnit XML. On 4-core GitHub Linux runners (972 tests),
   6 workers hit 1,936 tests/min on x86_64 (30 s) and 1,780 tests/min on arm64 (33 s), while 4 workers used
   the least CPU within 10% (32 s / 36 s). Run `throughput.py` once on your target runner to pick the sweet spot.
5. **Run affected tests only on PRs (`--record-deps` → `--affected-by`).**
   Record per-test class dependencies on `main`, then execute only the tests reachable from changed files on
   pull requests — keeping full runs for `main` and nightly builds. Inside the Linux Docker image (which has
   no `git`), write the changed-file list on the host (`git diff --name-only origin/main...HEAD > changed.txt`)
   and pass `--changed @changed.txt --repo /work`.
6. **Parallelize Flutter & React Native UI flows and trim headless rendering cost.**
   - **`journey.py` (Linux Docker image):** run `apksim --prepare app.apk` once, then run multiple journeys
     concurrently inside one container (each gets its own `--data-slots journey` slot and ephemeral control
     port). Pass `-- --anim-scale 0 --max-fps 30 --audio off` when flows do not assert animation timing or
     audio (cuts animated-screen CPU by ~3×).
   - **`apksim maestro`:** because Maestro uses local `adb` port 5037, parallelize flows across **separate
     containers** (or CI matrix shards), naming the flow files or flow folders explicitly so `config.yaml` and
     subflows are not run standalone.
   - **`snapshot.py`:** pass `-j N` matched to available cores (the default caps at 4).
7. **Benchmark `-- --uia adaptive` for UiAutomator and polling-heavy suites (releases after `0.108.0`).**
   `--uia classic` stays the default, but UiAutomator suites — especially with `--realtime-clock` or
   continuously animating screens — can cut idle and polling waits with `-- --uia adaptive` (and optionally
   `--jvm -Dapksim.uia.pollMethod=pkg.Class#method` for a dedicated deadline-based polling helper). Always
   verify with `throughput.py --arm ...` and `--compare-xml` first; see
   [compose.md](compose.md#adaptive-uiautomator-waits).

## Quick CLI reference

| Goal | Linux Docker (`ghcr.io/aglose/apksim:$APKSIM_VERSION`) | Apple Silicon Mac (installed via `install.sh` or Homebrew) |
|---|---|---|
| Preflight check | `docker run --rm -v "$PWD:/work" "$image" compat app.apk` | `apksim compat app.apk` |
| First-frame smoke test | `docker run --rm --init --network none -v "$PWD:/work" "$image" --headless --exit-after-first-frame --shot results/first-frame.png --timeout 120 --anr-timeout 10 app.apk` | `apksim --headless --no-network --exit-after-first-frame --shot results/first-frame.png --timeout 120 --anr-timeout 10 app.apk` |
| Instrumented tests (reference) | `docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=off --entrypoint instrument.py "$image" app.apk test.apk --shards 1 --xml results/junit.xml --bundles results/bundles` | `python3 "$scripts/instrument.py" app.apk test.apk --shards 1 --xml results/junit.xml --bundles results/bundles` |
| Instrumented tests (workers) | `docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings --entrypoint instrument.py "$image" app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles` | `APKSIM_TIMINGS="$PWD/timings" python3 "$scripts/instrument.py" app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles` |
| Multi-suite manifest | `docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings --entrypoint instrument.py "$image" --suites suites.txt --xml results/all.xml --bundles results/bundles` | `APKSIM_TIMINGS="$PWD/timings" python3 "$scripts/instrument.py" --suites suites.txt --xml results/all.xml --bundles results/bundles` |
| Benchmark worker counts | `docker run --rm --init -v "$PWD:/work" --entrypoint throughput.py "$image" app.apk test.apk --arms 'one workers-4 workers-auto' --rounds 3 --json results/times.json --markdown results/times.md --logs results/rounds` | `python3 "$scripts/throughput.py" app.apk test.apk --arms 'one workers-4 workers-auto' --rounds 3 --json results/times.json --markdown results/times.md --logs results/rounds` |
| Compare UiAutomator modes | `for i in 1 2 3; do docker run --rm --init -v "$PWD:/work" --entrypoint throughput.py "$image" app.apk test.apk --arm 'classic=--workers auto -- --uia classic' --arm 'engine=--workers auto -- --uia engine' --arm 'adaptive=--workers auto -- --uia adaptive' --rounds 1 --json "results/uia-r$i.json" --logs "results/uia-rounds-$i"; done && docker run --rm -v "$PWD:/work" --entrypoint throughput.py "$image" --table results/uia-r1.json results/uia-r2.json results/uia-r3.json --markdown results/uia.md` | `python3 "$scripts/throughput.py" app.apk test.apk --arm 'classic=--workers auto -- --uia classic' --arm 'engine=--workers auto -- --uia engine' --arm 'adaptive=--workers auto -- --uia adaptive' --rounds 3 --json results/uia.json --markdown results/uia.md --logs results/uia-rounds` |
| Verify XML equivalence | `docker run --rm -v "$PWD:/work" --entrypoint throughput.py "$image" --compare-xml results/ref.xml results/fresh.xml results/repeat1.xml results/repeat2.xml results/junit.xml` | `python3 "$scripts/throughput.py" --compare-xml results/ref.xml results/fresh.xml results/repeat1.xml results/repeat2.xml results/junit.xml` |
| Scripted UI journey | `docker run --rm --init -v "$PWD:/work" --entrypoint journey.py "$image" flow.json --start launch --apk app.apk --xml results/journey.xml --timeout 15 -- --permissions grant` | Linux image / source checkout only (`journey.py` is not in the Mac release; use `apksim maestro` or `drive.py` on Mac) |
| Golden screenshots | `docker run --rm --init -v "$PWD:/work" --entrypoint snapshot.py "$image" spec.json --apk app.apk --out results/snapshots` | `python3 "$scripts/snapshot.py" spec.json --apk app.apk --out results/snapshots` |
| Maestro flows | `docker run --rm --init -v "$PWD:/work" apksim-maestro maestro app.apk flows/ --format junit --output results/maestro.xml` *(derived image)* | `apksim maestro app.apk flows/ --format junit --output results/maestro.xml` |

On macOS, resolve `$scripts` from the installed `apksim` binary so the same command works for both Homebrew
and `install.sh`:

```bash
binary="${APKSIM_BIN_PATH:-$(command -v apksim)}"
scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
```

## Exit statuses to know in CI

- `apksim`: `0` finished, `1` runtime error, `2` bad CLI/APK, `10` uncaught app exception, `11` ANR watchdog
  (`--anr-timeout`), `124` wall timeout (`--timeout`), `134` native crash, `137` process killed
  ([exit-statuses.md](../exit-statuses.md)).
- `instrument.py` / `journey.py` / `snapshot.py`: `0` all passed, `1` test/step/diff failure, `2` bad arguments
  or startup error.
- `throughput.py`: exits `0` when benchmark runs produce test results even if tests fail — **never** use
  `throughput.py` as the pass/fail CI gate; use `instrument.py` (and `throughput.py --compare-xml` during tuning).
